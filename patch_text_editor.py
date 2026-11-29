#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video iOS: 텍스트 중앙 스냅 + 타임라인 트랙 세로 정렬.

기준 커밋: 219b4f4. patch_sticker_pack.py 적용 전후 모두 호환됩니다.
영상 미리보기의 캔버스 중심에서 가로/세로 독립 스냅, 빨간 가이드, 햅틱.
보조 트랙의 표시 순서를 드래그 또는 메뉴로 변경하고 프로젝트에 저장합니다.
메인 영상과 실제 영상 합성 레이어의 순서는 변경하지 않습니다.
기존 트랙의 좌우 시간 이동과 길이 조절은 유지합니다.

저장소 루트에서 실행:
    python3 patch_center_snap_track_order.py --check
    python3 patch_center_snap_track_order.py
    python3 patch_center_snap_track_order.py --reverse

충돌 시 파일을 수정하지 않습니다. 커밋/푸시, 네트워크 요청은 하지 않습니다.
"""
from __future__ import annotations
import argparse
import subprocess
import sys
from pathlib import Path

BASE_COMMIT = "219b4f4 (+ optional patch_sticker_pack.py)"
PATCH = r'''diff --git a/ios/VideoEditApp/Models/Project.swift b/ios/VideoEditApp/Models/Project.swift
index ec202e1..912e86e 100644
--- a/ios/VideoEditApp/Models/Project.swift
+++ b/ios/VideoEditApp/Models/Project.swift
@@ -844,6 +844,8 @@ struct EditProject: Identifiable, Codable, Hashable {
     var musicFile: String? = nil
     var overlays: [CanvasOverlay]? = nil
     var videoLayers: [VideoLayer]? = nil
+    // 타임라인 표시 순서만 저장합니다. 실제 합성 레이어의 앞뒤 순서는 유지합니다.
+    var timelineTrackOrder: [String]? = nil
 
     var canvasOverlays: [CanvasOverlay] {
         if let overlays { return overlays }
@@ -1059,6 +1061,7 @@ struct EditorSnapshot: Codable, Equatable {
     var musicFile: String? = nil
     var overlays: [CanvasOverlay]? = nil
     var videoLayers: [VideoLayer]? = nil
+    var timelineTrackOrder: [String]? = nil
     var name: String
 }
 
@@ -1182,3 +1185,57 @@ enum TimelineMath {
         return low...max(low + gap, min(duration, high + delta))
     }
 }
+
+// 정규화 좌표(0...1)의 중앙을 미리보기 화면 포인트 기준으로 스냅합니다.
+// 진입/이탈 문턱을 다르게 두어 중앙 근처에서 가이드가 깜빡이지 않게 합니다.
+enum CanvasCenterSnap {
+    struct Axes: Equatable {
+        var x = false
+        var y = false
+    }
+    struct Result: Equatable {
+        var point: CGPoint
+        var axes: Axes
+    }
+
+    static func resolve(raw: CGPoint, canvas: CGSize, inset: CGPoint = .zero,
+                        previous: Axes = Axes(), enter: CGFloat = 8, release: CGFloat = 15) -> Result {
+        func axis(_ value: CGFloat, dimension: CGFloat, margin: CGFloat, latched: Bool) -> (CGFloat, Bool) {
+            guard value.isFinite, dimension.isFinite, dimension > 0 else { return (0.5, false) }
+            let safeInset = min(0.5, max(0, margin.isFinite ? margin : 0))
+            let threshold = latched ? release : enter
+            if abs(value - 0.5) * dimension <= threshold { return (0.5, true) }
+            return (min(1 - safeInset, max(safeInset, value)), false)
+        }
+        let x = axis(raw.x, dimension: canvas.width, margin: inset.x, latched: previous.x)
+        let y = axis(raw.y, dimension: canvas.height, margin: inset.y, latched: previous.y)
+        return Result(point: CGPoint(x: x.0, y: y.0), axes: Axes(x: x.1, y: y.1))
+    }
+}
+
+// 메인 영상(V1)은 이 목록에 포함하지 않습니다. 삭제된 ID는 무시하고 새 트랙은 끝에 추가합니다.
+enum TimelineTrackOrder {
+    static func resolved(stored: [String]?, available: [String]) -> [String] {
+        let valid = Set(available)
+        var seen = Set<String>()
+        return ((stored ?? []) + available).filter { valid.contains($0) && seen.insert($0).inserted }
+    }
+
+    static func moving(_ id: String, to destination: Int, in order: [String]) -> [String] {
+        guard let source = order.firstIndex(of: id) else { return order }
+        let target = min(order.count - 1, max(0, destination))
+        guard source != target else { return order }
+        var result = order
+        result.remove(at: source)
+        result.insert(id, at: target)
+        return result
+    }
+
+    static func targetIndex(start: Int, translation: CGFloat, rowPitch: CGFloat, count: Int) -> Int {
+        guard count > 0 else { return 0 }
+        let safeStart = min(count - 1, max(0, start))
+        guard translation.isFinite, rowPitch.isFinite, rowPitch > 0 else { return safeStart }
+        let proposed = CGFloat(safeStart) + (translation / rowPitch).rounded()
+        return Int(min(CGFloat(count - 1), max(0, proposed)))
+    }
+}
diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index 6660cd7..ca5a623 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -486,6 +486,15 @@ private struct EditingPreviewSizeKey: PreferenceKey {
 
 private enum TrackKind: Hashable {
     case overlay(UUID), pip(UUID), cue(UUID), music
+
+    var storageID: String {
+        switch self {
+        case .overlay(let id): return "overlay:" + id.uuidString
+        case .pip(let id): return "pip:" + id.uuidString
+        case .cue(let id): return "cue:" + id.uuidString
+        case .music: return "music"
+        }
+    }
 }
 private struct StudioTrack: Identifiable {
     var id: TrackKind
@@ -501,6 +510,14 @@ private struct TransitionBoundary: Identifiable {
     let nextID: UUID
 }
 
+// 세로 정렬 드래그는 시간 이동 드래그와 별개의 상태입니다.
+private struct TrackRowDrag {
+    let id: TrackKind
+    let order: [String]
+    let startIndex: Int
+    var targetIndex: Int
+}
+
 private struct TrackDrag {
     var id: TrackKind
     var start: Double
@@ -642,6 +659,10 @@ struct EditorView: View {
     @State private var overlayPinch: (id: UUID, scale: Double)?
     @State private var overlayRotate: (id: UUID, degrees: Double)?
     @State private var trackDrag: TrackDrag?
+    @State private var trackRowDrag: TrackRowDrag?
+    @GestureState private var trackRowGestureActive = false
+    private let trackLaneHeight: CGFloat = 38
+    private let trackLaneSpacing: CGFloat = 4
     @State private var pipSelection: UUID?
     @State private var pipDragStart: CGPoint?
     @State private var pipDragPosition: CGPoint?
@@ -689,6 +710,8 @@ struct EditorView: View {
     @State private var editingOverlay: UUID?
     @State private var overlayDragStart: CGPoint?
     @State private var overlayDragPosition: (id: UUID, point: CGPoint)?
+    @State private var overlayCenterSnap = CanvasCenterSnap.Axes()
+    @GestureState private var overlayMoveGestureActive = false
     @State private var overlayBoxDrag: (id: UUID, initialWidth: Double, width: Double, initialHeight: Double, height: Double, changedWidth: Bool, changedHeight: Bool)?
     @State private var addingVideoLayer = false
     @State private var titleDraft = ""
@@ -799,7 +822,11 @@ struct EditorView: View {
         }
         .task(id: mediaMetadataKey) { await loadTrackMetadata() }
         .onChange(of: scenePhase) { _, phase in
-            if phase == .background { pausePlayback(); finishRecording() }
+            if phase == .background {
+                resetOverlayMove()
+                trackRowDrag = nil
+                pausePlayback(); finishRecording()
+            }
         }
         .onAppear {
             guard playerTimeObserver == nil else { return }
@@ -822,6 +849,8 @@ struct EditorView: View {
             refreshPreview()
         }
         .onDisappear {
+            resetOverlayMove()
+            trackRowDrag = nil
             // 전체화면 미리보기 전환 중에는 플레이어를 유지합니다.
             guard !showFullPreview else { return }
             finishRecording(); previewTask?.cancel(); trimPreviewTask?.cancel(); trimPreviewGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator?.cancelAllCGImageGeneration(); pausePlayback()
@@ -1207,6 +1236,9 @@ struct EditorView: View {
                             }
                             return OverlayAnimationState.value(for: item, time: animationTime, duration: project.duration)
                         }()
+                        // 드래그 중에는 텍스트의 일시적인 애니메이션 변위를 제거해
+                        // 표시되는 중심과 저장될 중심 및 가이드선이 일치하게 합니다.
+                        let displayedAnimation = item.text != nil && overlayDragPosition?.id == item.id ? OverlayAnimationState() : animation
                         ArtworkPreview(item: layoutItem, size: size, fontSize: layout.fontSize, gifURL: item.gifFile.map { library.projectFile($0, projectID: project.id) }, time: stickerMode && editingOverlay == item.id && item.gifFile != nil ? textAnimationPreviewTime : (trimOverlayTime ?? playhead) - (item.visibleFrom ?? 0))
                         // 기존 수동 불투명도는 텍스트에만 적용하고 선택 영역은 편집 가능하게 유지합니다.
                         .opacity(item.opacity(at: animationTime))
@@ -1233,35 +1265,8 @@ struct EditorView: View {
                                 else { beginStickerMode(item) }
                             }
                         }
-                        .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
-                            guard !isAnimationPreview, item.locked != true, !overlayDraftMode || editingOverlay == item.id else { return }
-                            if overlayDragStart == nil {
-                                pausePlayback()
-                                overlayDragStart = position
-                                overlaySelection = item.id
-                                selectedTrack = .overlay(item.id)
-                                pipSelection = nil
-                                activeTool = item.text == nil ? "스티커" : "텍스트"
-                            }
-                            guard let start = overlayDragStart else { return }
-                            let insetX = min(0.5, size.width / width / 2)
-                            let insetY = min(0.5, size.height / height / 2)
-                            let point = CGPoint(x: min(1 - insetX, max(insetX, start.x + value.translation.width / width)),
-                                                y: min(1 - insetY, max(insetY, start.y + value.translation.height / height)))
-                            overlayDragPosition = (item.id, point)
-                        }.onEnded { _ in
-                            defer { overlayDragStart = nil; overlayDragPosition = nil }
-                            guard let draft = overlayDragPosition, draft.id == item.id,
-                                  let index = project.overlays?.firstIndex(where: { $0.id == item.id }),
-                                  let start = overlayDragStart, hypot(draft.point.x - start.x, draft.point.y - start.y) > 0.0001 else { return }
-                            if !overlayDraftMode { pushUndo() }
-                            project.overlays?[index].x = draft.point.x
-                            project.overlays?[index].y = draft.point.y
-                            if item.motion != nil {
-                                project.overlays?[index].motion = MotionPoint.setting(item.motion, time: playhead, position: draft.point)
-                            }
-                            if !overlayDraftMode { persist() }
-                        })
+                        .gesture(overlayMoveGesture(item: item, position: position, size: size,
+                                                    canvas: CGSize(width: width, height: height), isAnimationPreview: isAnimationPreview))
                         .overlay(alignment: .bottomTrailing) {
                             if showsResizeHandle {
                                 Image(systemName: "arrow.up.left.and.arrow.down.right")
@@ -1326,15 +1331,103 @@ struct EditorView: View {
                         // 텍스트, 배경, 선택 테두리와 핸들을 하나의 좌표계에서 변환합니다.
                         // 크기/회전/페이드는 장식을 추가한 뒤 적용해야 서로 어긋나지 않습니다.
                         .compositingGroup()
-                        .scaleEffect(animation.scale * item.scale(at: animationTime) / item.safeScale)
-                        .rotationEffect(.degrees(item.rotation(at: animationTime) + animation.rotation))
-                        .opacity(animation.opacity)
-                        .position(x: (position.x + animation.x) * width, y: (position.y + animation.y) * height)
+                        .scaleEffect(displayedAnimation.scale * item.scale(at: animationTime) / item.safeScale)
+                        .rotationEffect(.degrees(item.rotation(at: animationTime) + displayedAnimation.rotation))
+                        .opacity(displayedAnimation.opacity)
+                        .position(x: (position.x + displayedAnimation.x) * width, y: (position.y + displayedAnimation.y) * height)
                     }
+                    overlayCenterGuides(width: width, height: height)
                 }.frame(width: width, height: height)
                     .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
             }
         }.allowsHitTesting(!showFullPreview && trimDragClipID == nil)
+        .onChange(of: overlayMoveGestureActive) { _, active in
+            guard !active else { return }
+            DispatchQueue.main.async {
+                if !overlayMoveGestureActive { resetOverlayMove() }
+            }
+        }
+    }
+
+    private func overlayMoveGesture(item: CanvasOverlay, position: CGPoint, size: CGSize,
+                                    canvas: CGSize, isAnimationPreview: Bool) -> some Gesture {
+        let width = max(1, canvas.width)
+        let height = max(1, canvas.height)
+        return DragGesture(coordinateSpace: .global)
+            .updating($overlayMoveGestureActive) { _, state, transaction in
+                state = true; transaction.disablesAnimations = true
+            }
+            .onChanged { value in
+                guard !isAnimationPreview, item.locked != true, !overlayDraftMode || editingOverlay == item.id else { return }
+                guard overlayDragPosition == nil || overlayDragPosition?.id == item.id else { return }
+                if overlayDragStart == nil {
+                    pausePlayback()
+                    overlayDragStart = position
+                    overlayCenterSnap = CanvasCenterSnap.Axes()
+                    overlaySelection = item.id
+                    selectedTrack = .overlay(item.id)
+                    pipSelection = nil
+                    activeTool = item.text == nil ? "스티커" : "텍스트"
+                }
+                guard let start = overlayDragStart else { return }
+                let insetX = min(0.5, size.width / width / 2)
+                let insetY = min(0.5, size.height / height / 2)
+                let raw = CGPoint(x: start.x + value.translation.width / width,
+                                  y: start.y + value.translation.height / height)
+                if item.text != nil {
+                    let snapped = CanvasCenterSnap.resolve(raw: raw, canvas: CGSize(width: width, height: height),
+                                                           inset: CGPoint(x: insetX, y: insetY), previous: overlayCenterSnap)
+                    if (snapped.axes.x && !overlayCenterSnap.x) || (snapped.axes.y && !overlayCenterSnap.y) {
+                        UISelectionFeedbackGenerator().selectionChanged()
+                    }
+                    if overlayCenterSnap != snapped.axes { overlayCenterSnap = snapped.axes }
+                    if overlayDragPosition?.point != snapped.point { overlayDragPosition = (item.id, snapped.point) }
+                } else {
+                    overlayCenterSnap = CanvasCenterSnap.Axes()
+                    overlayDragPosition = (item.id, CGPoint(x: min(1 - insetX, max(insetX, raw.x)),
+                                                           y: min(1 - insetY, max(insetY, raw.y))))
+                }
+            }
+            .onEnded { _ in
+                guard overlayDragPosition?.id == item.id else { return }
+                defer { resetOverlayMove() }
+                guard let draft = overlayDragPosition, draft.id == item.id,
+                      let index = project.overlays?.firstIndex(where: { $0.id == item.id }),
+                      let start = overlayDragStart, hypot(draft.point.x - start.x, draft.point.y - start.y) > 0.0001 else { return }
+                if !overlayDraftMode { pushUndo() }
+                project.overlays?[index].x = draft.point.x
+                project.overlays?[index].y = draft.point.y
+                if item.motion != nil {
+                    project.overlays?[index].motion = MotionPoint.setting(item.motion, time: playhead, position: draft.point)
+                }
+                if !overlayDraftMode { persist() }
+            }
+    }
+
+    @ViewBuilder
+    private func overlayCenterGuides(width: CGFloat, height: CGFloat) -> some View {
+        if overlayMoveGestureActive && overlayDragPosition != nil && !showFullPreview {
+            // 실제 영상 사각형에만 표시되는 편집용 가이드입니다. 내보내기에는 포함되지 않습니다.
+            let guideColor = Color(red: 1, green: 0.18, blue: 0.25)
+            if overlayCenterSnap.x {
+                Rectangle().fill(guideColor).frame(width: 2, height: height)
+                    .shadow(color: .black.opacity(0.8), radius: 1)
+                    .position(x: width / 2, y: height / 2).allowsHitTesting(false)
+                    .accessibilityHidden(true)
+            }
+            if overlayCenterSnap.y {
+                Rectangle().fill(guideColor).frame(width: width, height: 2)
+                    .shadow(color: .black.opacity(0.8), radius: 1)
+                    .position(x: width / 2, y: height / 2).allowsHitTesting(false)
+                    .accessibilityHidden(true)
+            }
+        }
+    }
+
+    private func resetOverlayMove() {
+        overlayDragStart = nil
+        overlayDragPosition = nil
+        overlayCenterSnap = CanvasCenterSnap.Axes()
     }
 
     private func textPreviewItem(_ item: CanvasOverlay) -> CanvasOverlay {
@@ -1442,7 +1535,9 @@ struct EditorView: View {
             rows.append(StudioTrack(id: .cue(cue.id), title: cue.label, icon: cue.kind == "music" ? "music.note" : "waveform", color: AppTheme.audio,
                                     start: cue.start, end: min(project.duration, cue.start + duration), editableEdges: audioSourceEnds[cue.file] != nil))
         }
-        return rows
+        let order = TimelineTrackOrder.resolved(stored: project.timelineTrackOrder, available: rows.map { $0.id.storageID })
+        let byID = Dictionary(rows.map { ($0.id.storageID, $0) }, uniquingKeysWith: { first, _ in first })
+        return order.compactMap { byID[$0] }
     }
 
     private var timeline: some View {
@@ -1450,6 +1545,10 @@ struct EditorView: View {
             HStack(spacing: 8) {
                 Text("타임라인").font(.system(size: 12, weight: .bold))
                 Text("\(studioTracks.count + 1)개 트랙").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
+                if studioTracks.count > 1 {
+                    Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .medium))
+                        .foregroundStyle(AppTheme.secondaryText).accessibilityLabel("트랙 왼쪽 손잡이로 위아래 순서 이동")
+                }
                 Spacer(minLength: 0)
                 Button { zoomTimeline(by: 1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel("타임라인 축소")
                 Button { zoomTimeline(by: 1.5) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 40, height: 44) }.accessibilityLabel("타임라인 확대")
@@ -1472,7 +1571,7 @@ struct EditorView: View {
                     }.frame(height: 26)
                     ZStack(alignment: .topLeading) {
                         ScrollView(.vertical) {
-                            VStack(spacing: 4) {
+                            VStack(spacing: trackLaneSpacing) {
                                 HStack(spacing: 0) {
                                     laneLabel("V1", icon: "film.fill", color: AppTheme.video, width: labelWidth)
                                     ZStack(alignment: .leading) {
@@ -1501,16 +1600,24 @@ struct EditorView: View {
                                     }.frame(width: width, height: 56, alignment: .leading).clipped()
                                         .contentShape(Rectangle()).simultaneousGesture(scrubGesture(pps: pps))
                                 }
-                                ForEach(studioTracks) { row in
+                                let rows = studioTracks
+                                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                     HStack(spacing: 0) {
-                                        Button { selectTrack(row) } label: {
-                                            laneLabel(row.icon == "rectangle.on.rectangle" ? "V+" : (row.icon == "textformat" ? "T" : ""), icon: row.icon, color: row.color, width: labelWidth)
-                                        }.buttonStyle(.plain).accessibilityLabel("트랙 선택: \(row.title)")
+                                        trackOrderHandle(row, index: index, count: rows.count, width: labelWidth)
                                         timelineRow(row, width: width, pps: pps)
                                     }
+                                    .background(trackRowDrag?.id == row.id ? AppTheme.accent.opacity(0.12) : .clear)
+                                    .overlay {
+                                        if let drag = trackRowDrag, drag.targetIndex == index, drag.startIndex != index {
+                                            Rectangle().fill(AppTheme.accent).frame(height: 2)
+                                                .frame(maxHeight: .infinity, alignment: index < drag.startIndex ? .top : .bottom)
+                                                .allowsHitTesting(false)
+                                        }
+                                    }
                                 }
                             }.padding(.bottom, 4)
                         }.scrollIndicators(.visible)
+                        .scrollDisabled(trackRowDrag != nil)
                         Rectangle().fill(AppTheme.accent).frame(width: 2)
                             .frame(maxHeight: .infinity).offset(x: labelWidth + width / 2 - 1 - CGFloat(timelineViewportOffset) * pps).allowsHitTesting(false)
                     }
@@ -1526,6 +1633,82 @@ struct EditorView: View {
                 Button { zoomTimeline(by: 1, fit: true) } label: { Label("전체 보기", systemImage: "arrow.left.and.right").frame(minHeight: 30) }
             }.font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
         }.padding(.top, 3).background(AppTheme.surface).accessibilityIdentifier("editor.timeline")
+        .onChange(of: trackRowGestureActive) { _, active in
+            // 시스템이 드래그를 취소하면 저장된 순서는 그대로 두고 표시만 정리합니다.
+            guard !active else { return }
+            DispatchQueue.main.async {
+                if !trackRowGestureActive { trackRowDrag = nil }
+            }
+        }
+    }
+
+    private func trackOrderHandle(_ row: StudioTrack, index: Int, count: Int, width: CGFloat) -> some View {
+        Button { selectTrack(row) } label: {
+            HStack(spacing: 5) {
+                Image(systemName: row.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(row.color)
+                if count > 1 {
+                    Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .semibold))
+                        .foregroundStyle(trackRowDrag?.id == row.id ? AppTheme.accent : AppTheme.secondaryText)
+                }
+            }.frame(width: width, height: trackLaneHeight)
+                .background(AppTheme.background.opacity(0.55)).contentShape(Rectangle())
+        }
+        .buttonStyle(.plain)
+        .accessibilityLabel("트랙 선택 및 순서 이동: \(row.title)")
+        .accessibilityHint("손잡이를 위아래로 드래그하세요. 영상 합성 순서나 재생 시간은 변경하지 않습니다.")
+        .highPriorityGesture(trackRowOrderGesture(row))
+        .contextMenu {
+            Button { moveTrackRow(row.id, to: index - 1) } label: { Label("위로 이동", systemImage: "arrow.up") }.disabled(index == 0)
+            Button { moveTrackRow(row.id, to: index + 1) } label: { Label("아래로 이동", systemImage: "arrow.down") }.disabled(index == count - 1)
+            Button { moveTrackRow(row.id, to: 0) } label: { Label("첫 번째로 이동", systemImage: "arrow.up.to.line") }.disabled(index == 0)
+            Button { moveTrackRow(row.id, to: count - 1) } label: { Label("마지막으로 이동", systemImage: "arrow.down.to.line") }.disabled(index == count - 1)
+        }
+        .accessibilityAction(named: Text("위로 이동")) { moveTrackRow(row.id, to: index - 1) }
+        .accessibilityAction(named: Text("아래로 이동")) { moveTrackRow(row.id, to: index + 1) }
+    }
+
+    private func trackRowOrderGesture(_ row: StudioTrack) -> some Gesture {
+        DragGesture(minimumDistance: 5, coordinateSpace: .global)
+            .updating($trackRowGestureActive) { _, state, transaction in
+                state = true; transaction.disablesAnimations = true
+            }
+            .onChanged { event in
+                guard trackDrag == nil, trimDragClipID == nil, clipDragID == nil, scrubStart == nil else { return }
+                if trackRowDrag == nil {
+                    guard abs(event.translation.height) > abs(event.translation.width) else { return }
+                    let order = studioTracks.map { $0.id.storageID }
+                    guard order.count > 1, let index = order.firstIndex(of: row.id.storageID) else { return }
+                    pausePlayback(); selectTrack(row, seekIfOutside: false)
+                    trackRowDrag = TrackRowDrag(id: row.id, order: order, startIndex: index, targetIndex: index)
+                }
+                guard let drag = trackRowDrag, drag.id == row.id else { return }
+                let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: event.translation.height,
+                                                            rowPitch: trackLaneHeight + trackLaneSpacing, count: drag.order.count)
+                if target != drag.targetIndex {
+                    trackRowDrag?.targetIndex = target
+                    UISelectionFeedbackGenerator().selectionChanged()
+                }
+            }
+            .onEnded { event in
+                guard let drag = trackRowDrag, drag.id == row.id else { return }
+                trackRowDrag = nil
+                guard studioTracks.map({ $0.id.storageID }) == drag.order else { return }
+                let target = TimelineTrackOrder.targetIndex(start: drag.startIndex, translation: event.translation.height,
+                                                            rowPitch: trackLaneHeight + trackLaneSpacing, count: drag.order.count)
+                moveTrackRow(row.id, to: target)
+            }
+    }
+
+    private func moveTrackRow(_ id: TrackKind, to index: Int) {
+        let order = studioTracks.map { $0.id.storageID }
+        let changed = TimelineTrackOrder.moving(id.storageID, to: index, in: order)
+        guard changed != order else { return }
+        pausePlayback()
+        pushUndo()
+        withAnimation(.easeInOut(duration: 0.18)) {
+            project.timelineTrackOrder = changed
+        }
+        persist()
     }
 
     private var layerManagementMenu: some View {
@@ -1615,7 +1798,7 @@ struct EditorView: View {
 
     private func scrubGesture(pps: CGFloat) -> some Gesture {
         DragGesture(minimumDistance: 10, coordinateSpace: .global).onChanged { value in
-            guard trimDragClipID == nil, clipDragID == nil, trackDrag == nil else { return }
+            guard trimDragClipID == nil, clipDragID == nil, trackDrag == nil, trackRowDrag == nil else { return }
             guard scrubStart != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
             if scrubStart == nil { pausePlayback(); scrubStart = timelineCenterTime }
             seek(to: (scrubStart ?? playhead) - Double(value.translation.width / pps))
@@ -1697,7 +1880,7 @@ struct EditorView: View {
             .offset(x: width / 2 + CGFloat(range.lowerBound - timelineCenterTime) * pps)
             .accessibilityLabel("\(row.title), \(range.lowerBound.timeLabel)부터 \(range.upperBound.timeLabel)까지\(locked ? ", 잠김" : "")\(hidden ? ", 숨김 또는 음소거" : "")")
             .accessibilityAddTraits(selected ? .isSelected : [])
-        }.frame(width: width, height: 38, alignment: .leading).clipped()
+        }.frame(width: width, height: trackLaneHeight, alignment: .leading).clipped()
     }
 
     private func laneHandle(_ row: StudioTrack, leading: Bool, pps: CGFloat) -> some View {
@@ -1709,7 +1892,7 @@ struct EditorView: View {
 
     private func trackGesture(_ row: StudioTrack, leading: Bool?, pps: CGFloat) -> some Gesture {
         DragGesture(minimumDistance: 5, coordinateSpace: .global).onChanged { event in
-            guard !isTrackLocked(row.id) else { return }
+            guard !isTrackLocked(row.id), trackRowDrag == nil else { return }
             if trackDrag == nil {
                 guard abs(event.translation.width) > abs(event.translation.height) else { return }
                 pausePlayback(); selectTrack(row, seekIfOutside: false)
@@ -2578,6 +2761,7 @@ struct EditorView: View {
     }
 
     private func finishTextMode(save: Bool) {
+        resetOverlayMove()
         textFocused = false
         let value = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
         if !save || value.isEmpty {
@@ -3164,8 +3348,7 @@ struct EditorView: View {
         stickerModeHistory = []
         stickerModeRedo = []
         editingOverlay = nil
-        overlayDragStart = nil
-        overlayDragPosition = nil
+        resetOverlayMove()
         overlayPinch = nil
         overlayRotate = nil
         inspectorOpen = true
@@ -4661,10 +4844,10 @@ struct EditorView: View {
         mutation(&project.clips[index]); persist()
     }
 
-    private func snapshot() -> EditorSnapshot { EditorSnapshot(clips: project.clips, canvas: project.canvas, titleOverlay: project.titleOverlay, sparkleOverlay: project.sparkleOverlay, cues: project.cues, musicStart: project.musicStart, musicFile: project.musicFile, overlays: project.overlays, videoLayers: project.videoLayers, name: project.name) }
+    private func snapshot() -> EditorSnapshot { EditorSnapshot(clips: project.clips, canvas: project.canvas, titleOverlay: project.titleOverlay, sparkleOverlay: project.sparkleOverlay, cues: project.cues, musicStart: project.musicStart, musicFile: project.musicFile, overlays: project.overlays, videoLayers: project.videoLayers, timelineTrackOrder: project.timelineTrackOrder, name: project.name) }
     private func pushUndo(_ state: EditorSnapshot? = nil) { history.append(state ?? snapshot()); if history.count > 50 { history.removeFirst() }; redoHistory.removeAll() }
-    private func undo() { guard let state = history.popLast() else { return }; redoHistory.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }
-    private func redo() { guard let state = redoHistory.popLast() else { return }; history.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }
+    private func undo() { guard let state = history.popLast() else { return }; redoHistory.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }
+    private func redo() { guard let state = redoHistory.popLast() else { return }; history.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; project.timelineTrackOrder = state.timelineTrackOrder; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }
 
     private func splitSelected() {
         guard let clip = selectedClip else { return }
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index 6b50486..907f959 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -5,6 +5,48 @@ import AVFoundation
 @testable import VideoEditApp
 
 final class ProjectModelTests: XCTestCase {
+    func testCanvasCenterSnapIndependentAxesAndHysteresis() {
+        let canvas = CGSize(width: 300, height: 600)
+        let first = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.52, y: 0.4), canvas: canvas)
+        XCTAssertEqual(first.point.x, 0.5)
+        XCTAssertEqual(first.point.y, 0.4)
+        XCTAssertTrue(first.axes.x)
+        XCTAssertFalse(first.axes.y)
+        let kept = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.54, y: 0.51), canvas: canvas, previous: first.axes)
+        XCTAssertEqual(kept.point, CGPoint(x: 0.5, y: 0.5))
+        XCTAssertTrue(kept.axes.x && kept.axes.y)
+        let escaped = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.56, y: 0.53), canvas: canvas, previous: kept.axes)
+        XCTAssertEqual(escaped.point, CGPoint(x: 0.56, y: 0.53))
+        XCTAssertFalse(escaped.axes.x || escaped.axes.y)
+        let bounded = CanvasCenterSnap.resolve(raw: CGPoint(x: -0.5, y: 1.5), canvas: canvas,
+                                               inset: CGPoint(x: 0.15, y: 0.2))
+        XCTAssertEqual(bounded.point, CGPoint(x: 0.15, y: 0.8))
+        XCTAssertFalse(bounded.axes.x || bounded.axes.y)
+        XCTAssertFalse(CanvasCenterSnap.resolve(raw: CGPoint(x: 0.5, y: 0.5), canvas: .zero).axes.x)
+    }
+
+    func testTimelineTrackOrderMovesAndPreservesProjectData() throws {
+        let items = ["pip:1", "overlay:2", "music", "cue:3"]
+        XCTAssertEqual(TimelineTrackOrder.resolved(stored: ["music", "deleted", "music"], available: items),
+                       ["music", "pip:1", "overlay:2", "cue:3"])
+        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: -22, rowPitch: 42, count: 4), 0)
+        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: 90, rowPitch: 42, count: 4), 3)
+        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 3, translation: 999, rowPitch: 42, count: 4), 3)
+        let order = TimelineTrackOrder.moving("overlay:2", to: 3, in: items)
+        XCTAssertEqual(order, ["pip:1", "music", "cue:3", "overlay:2"])
+        XCTAssertEqual(TimelineTrackOrder.moving("missing", to: 0, in: items), items)
+        var project = EditProject(name: "테스트", clips: [])
+        project.overlays = [CanvasOverlay(text: "A", x: 0.3, y: 0.7), CanvasOverlay(text: "B", x: 0.5, y: 0.5)]
+        let original = project.canvasOverlays
+        XCTAssertNil(project.timelineTrackOrder)
+        project.timelineTrackOrder = order
+        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
+        XCTAssertEqual(decoded.timelineTrackOrder, order)
+        XCTAssertEqual(decoded.canvasOverlays, original)
+        let snapshot = EditorSnapshot(clips: [], timelineTrackOrder: order, name: "테스트")
+        XCTAssertEqual(try JSONDecoder().decode(EditorSnapshot.self, from: JSONEncoder().encode(snapshot)).timelineTrackOrder, order)
+    }
+
     @MainActor
     func testFontImportValidTTFAndOTFReuseAndRejectInvalidFiles() throws {
         // 테스트용으로 자체 생성한 사각형 글리프 폰트입니다. 외부 글꼴을 포함하지 않습니다.
'''

def git(root: Path, *args: str, data: bytes | None = None):
    return subprocess.run(["git", "-C", str(root), *args], input=data,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main() -> int:
    parser = argparse.ArgumentParser(description="iOS 텍스트 중앙 스냅 및 트랙 정렬 패치")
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
                print("이미 원래 상태입니다." if args.reverse else "텍스트 스냅 및 트랙 정렬 패치가 이미 적용되어 있습니다.")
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
        print("텍스트 스냅 및 트랙 정렬 패치 복원 완료." if args.reverse else
              "텍스트 중앙 스냅 + 타임라인 트랙 세로 정렬 패치 완료.")
        print("git status --short 로 변경 파일을 확인하세요.")
        return 0
    except OSError as error:
        print(f"실행 오류: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
