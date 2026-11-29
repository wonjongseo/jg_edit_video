#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video iOS: 클립 선택과 재생 커서 이동 분리.

기준: patch_timeline_clip_tap_fix.py 적용 후.
- 모든 타임라인 클립 클릭/트랙 이름 버튼: 선택만 수행.
- 오디오 키프레임 모드에서 보이는 다이아몬드 직접 탭: 해당 시간으로 이동.
- 시간 눈금 탭, 일반 가로 드래그는 탐색.
- 길게 눌러 이동 및 양끝 트림 동작 유지. 메인 영상 트림 종료 시 기존 재생 시간 유지.
- 빈 영역 탭으로 선택 해제.

저장소 루트에서 실행:
    python3 patch_timeline_selection_keep_playhead.py --check
    python3 patch_timeline_selection_keep_playhead.py
    python3 patch_timeline_selection_keep_playhead.py --reverse
"""
from __future__ import annotations
import argparse
import subprocess
import sys
from pathlib import Path

BASE_COMMIT = "patch_timeline_clip_tap_fix.py applied"
PATCH = r'''diff --git a/ios/VideoEditApp/Models/Project.swift b/ios/VideoEditApp/Models/Project.swift
index 7312c63..d800076 100644
--- a/ios/VideoEditApp/Models/Project.swift
+++ b/ios/VideoEditApp/Models/Project.swift
@@ -1667,6 +1667,16 @@ struct TimelineAudioSlice: Equatable {
     func fraction(at localX: CGFloat) -> Double {
         startFraction + (endFraction - startFraction) * Double(min(1, max(0, localX / width)))
     }
+
+    // 렌더링과 터치 판정에 동일한 좌표를 사용합니다. 보이는 구간만 기준으로 계산합니다.
+    func markerCenter(_ marker: TimelineAudioMarker, in size: CGSize) -> CGPoint {
+        let span = max(Double.leastNonzeroMagnitude, endFraction - startFraction)
+        let x = size.width * CGFloat((marker.fraction - startFraction) / span)
+        let top: CGFloat = 4
+        let bottom = max(top, size.height - 4)
+        return CGPoint(x: min(max(0, size.width - 4), max(4, x)),
+                       y: bottom - CGFloat(marker.value) * (bottom - top))
+    }
 }
 
 struct TimelineAudioMarker: Equatable {
@@ -1691,6 +1701,20 @@ struct TimelineAudioAnnotations {
         }.sorted { $0.fraction < $1.fraction }
     }
 
+    // 표식 근처(9pt)만 명시적인 키프레임 선택으로 인정합니다.
+    func keyframe(at location: CGPoint, in slice: TimelineAudioSlice, size: CGSize) -> TimelineAudioMarker? {
+        guard slice.endFraction > slice.startFraction, size.width > 0, size.height > 0 else { return nil }
+        func distanceSquared(_ marker: TimelineAudioMarker) -> CGFloat {
+            let center = slice.markerCenter(marker, in: size)
+            let dx = center.x - location.x, dy = center.y - location.y
+            return dx * dx + dy * dy
+        }
+        return keyframes
+            .filter { $0.fraction >= slice.startFraction && $0.fraction <= slice.endFraction }
+            .filter { distanceSquared($0) <= 81 }
+            .min { distanceSquared($0) < distanceSquared($1) }
+    }
+
     func fadeLevel(at fraction: Double) -> Double {
         let position = min(1, max(0, fraction))
         let incoming = fadeInFraction > 0 ? min(1, position / fadeInFraction) : 1
diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index 1cb701a..de0934d 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -785,8 +785,9 @@ private struct TimelineAudioAnnotationsView: View {
                 context.stroke(line, with: .color(AppTheme.accent), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
             }
             for marker in annotations.keyframes where marker.fraction >= start && marker.fraction <= end {
-                let centerX = min(max(0, size.width - 4), max(4, x(marker.fraction)))
-                let centerY = y(marker.value)
+                let center = slice.markerCenter(marker, in: size)
+                let centerX = center.x
+                let centerY = center.y
                 let radius: CGFloat = 4
                 let diamond = Path { path in
                     path.move(to: CGPoint(x: centerX, y: centerY - radius))
@@ -2227,6 +2228,8 @@ struct EditorView: View {
                         laneLabel("V1", icon: "film.fill", color: AppTheme.video, width: labelWidth)
                         ZStack(alignment: .leading) {
                             AppTheme.elevated.opacity(0.6)
+                                .contentShape(Rectangle())
+                                .onTapGesture { clearTimelineSelection() }
                             HStack(spacing: 0) {
                                 ForEach(project.clips) { clip in
                                     clipTile(clip, timelineWidth: width).frame(width: max(1, pps * clip.duration))
@@ -2282,10 +2285,10 @@ struct EditorView: View {
         }
     }
 
-    private func selectLane(_ lane: StudioLane, seekIfOutside: Bool = true) {
+    private func selectLane(_ lane: StudioLane) {
         if let clip = lane.clips.first(where: { $0.id == selectedTrack }) ??
                       lane.clips.first(where: { playhead >= $0.start && playhead < $0.end }) ?? lane.clips.first {
-            selectTrack(clip, seekIfOutside: seekIfOutside)
+            selectTrack(clip)
         }
     }
 
@@ -2364,7 +2367,7 @@ struct EditorView: View {
                     let order = lanes.map { $0.id.storageID }
                     guard order.count > 1, let index = order.firstIndex(of: row.id.storageID) else { return }
                     let rowPitches = lanes.map { laneHeight($0) + trackLaneSpacing }
-                    pausePlayback(); selectLane(row, seekIfOutside: false)
+                    pausePlayback(); selectLane(row)
                     trackRowDrag = TrackRowDrag(id: row.id, order: order, rowPitches: rowPitches, startIndex: index, targetIndex: index)
                 }
                 guard let drag = trackRowDrag, drag.id == row.id else { return }
@@ -2499,7 +2502,24 @@ struct EditorView: View {
         }
     }
 
-    private func selectTrack(_ row: StudioTrack, seekIfOutside: Bool = true) {
+    private func clearTimelineSelection() {
+        guard canSelectTimelineClipByTap, !audioBusy else { return }
+        selectedClipID = nil; selectedTrack = nil
+        overlaySelection = nil; pipSelection = nil
+        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
+        audioFadeDraft = nil; audioRevealTrackID = nil
+        activeTool = "자르기"; inspectorOpen = false
+    }
+
+    private func selectMainTimelineClip(_ clip: EditClip) {
+        selectedClipID = clip.id; selectedTrack = nil
+        pipSelection = nil; overlaySelection = nil
+        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
+        audioFadeDraft = nil; audioRevealTrackID = nil
+        activeTool = "자르기"; inspectorOpen = true
+    }
+
+    private func selectTrack(_ row: StudioTrack) {
         if selectedTrack != row.id {
             audioTimelineTool = nil
             audioSpeedDraft = nil
@@ -2516,7 +2536,6 @@ struct EditorView: View {
         case .cue, .music: activeTool = "오디오"
         }
         inspectorOpen = true
-        if seekIfOutside && (playhead < row.start || playhead >= row.end) { seek(to: row.start) }
     }
 
     private func displayRange(_ row: StudioTrack) -> ClosedRange<Double> {
@@ -2551,6 +2570,7 @@ struct EditorView: View {
         return ZStack(alignment: .leading) {
             AppTheme.elevated.opacity(0.48)
                 .contentShape(Rectangle()).gesture(scrubGesture(pps: pps))
+                .simultaneousGesture(TapGesture().onEnded { _ in clearTimelineSelection() })
             ForEach(lane.clips) { clip in
                 timelineClip(clip, width: width, pps: pps, laneHeight: height)
                     .zIndex(trackDrag?.id == clip.id ? 2 : selectedTrack == clip.id ? 1 : 0)
@@ -2652,7 +2672,8 @@ struct EditorView: View {
             })
             .accessibilityLabel(linked ? row.title : "\(row.title), 클립 이동")
             .accessibilityHint(linked ? "탭하여 선택. 연결 해제 후 따로 이동할 수 있습니다" : "탭하여 선택, 길게 누른 후 좌우로 드래그하여 이동")
-            audioTimelineWaveform(row, media: media, slice: slice, annotations: annotations, pps: pps)
+            audioTimelineWaveform(row, media: media, slice: slice, annotations: annotations,
+                                  pps: pps, height: height - headerHeight)
                 .opacity(muted ? 0.48 : 1)
         }
         .frame(width: max(1, slice.width), height: height)
@@ -2674,11 +2695,11 @@ struct EditorView: View {
         }
         .offset(x: slice.x)
         .accessibilityAddTraits(selected ? .isSelected : [])
-        .accessibilityHint(linked ? "영상과 함께 이동합니다. 파형 탭으로 재생 위치 이동" : "길게 누르고 좌우로 드래그하여 클립 이동, 파형 탭으로 재생 위치 이동")
+        .accessibilityHint(linked ? "영상과 함께 이동합니다. 파형 탭으로 선택" : "길게 누르고 좌우로 드래그하여 클립 이동, 파형 탭으로 선택")
     }
 
     private func audioTimelineWaveform(_ row: StudioTrack, media: TimelineAudioMedia, slice: TimelineAudioSlice,
-                                       annotations: TimelineAudioAnnotations, pps: CGFloat) -> some View {
+                                       annotations: TimelineAudioAnnotations, pps: CGFloat, height: CGFloat) -> some View {
         let range = media.range
         let fractionSpan = slice.endFraction - slice.startFraction
         return ZStack {
@@ -2689,32 +2710,26 @@ struct EditorView: View {
             TimelineAudioAnnotationsView(annotations: annotations, slice: slice,
                                          activeFraction: audioTimelineTool == .keyframe && selectedTrack == row.id &&
                                             playhead >= range.start && playhead <= range.end ? range.fraction(at: playhead) : nil)
-        }.frame(maxWidth: .infinity, maxHeight: .infinity)
+        }.frame(maxWidth: .infinity).frame(height: max(1, height))
             .contentShape(Rectangle())
             .gesture(clipMoveOrScrubGesture(row, pps: pps))
             .simultaneousGesture(SpatialTapGesture().onEnded { event in
                 guard canSelectTimelineClipByTap else { return }
-                let fraction = slice.fraction(at: event.location.x)
-                let snapDistance = fractionSpan * Double(7 / max(1, slice.width))
-                let marker = annotations.keyframes.filter { $0.fraction >= slice.startFraction && $0.fraction <= slice.endFraction }
-                    .min(by: { abs($0.fraction - fraction) < abs($1.fraction - fraction) })
-                let target: Double
-                if audioTimelineTool == .keyframe, selectedTrack == row.id, let marker,
-                   abs(marker.fraction - fraction) <= snapDistance {
-                    target = marker.fraction
+                // 이미 선택한 클립의 키프레임 표식만 탐색 예외로 처리합니다.
+                if activeTool == "오디오", audioTimelineTool == .keyframe, selectedTrack == row.id,
+                   let marker = annotations.keyframe(at: event.location, in: slice,
+                                                    size: CGSize(width: max(1, slice.width), height: max(1, height))) {
+                    seek(to: range.time(at: marker.fraction))
                 } else {
-                    target = fraction
+                    selectTrack(row)
                 }
-                selectTrack(row, seekIfOutside: false)
-                seek(to: range.time(at: target))
             })
             .accessibilityElement(children: .ignore)
             .accessibilityLabel("\(row.title) 파형, \(range.start.timeLabel)부터 \(range.end.timeLabel)까지")
-            .accessibilityHint(isLinkedOriginalTrack(row.id) ? "파형을 탭하거나 드래그하여 탐색. 연결 해제 후 독립 이동 가능" : "탭 또는 일반 가로 드래그로 탐색, 길게 누른 후 좌우 드래그로 클립 이동")
+            .accessibilityHint(isLinkedOriginalTrack(row.id) ? "탭하여 선택, 가로 드래그로 탐색. 연결 해제 후 독립 이동 가능" : "탭하여 선택, 가로 드래그로 탐색, 길게 누른 후 좌우로 이동")
             .accessibilityAddTraits(.isButton)
             .accessibilityAction {
-                selectTrack(row, seekIfOutside: false)
-                seek(to: range.time(at: (slice.startFraction + slice.endFraction) / 2))
+                selectTrack(row)
             }
     }
 
@@ -2822,7 +2837,7 @@ struct EditorView: View {
                 trackDrag?.delta = Double(event.translation.width / pps)
                 let range = displayRange(current)
                 trackDrag = nil
-                selectTrack(current, seekIfOutside: false)
+                selectTrack(current)
                 guard abs(range.lowerBound - drag.start) > 0.001 else { return }
                 applyTrackRange(current, range: range, edge: nil)
             }
@@ -2837,7 +2852,7 @@ struct EditorView: View {
                   !(audioTimelineTool == .speed && selectedTrack == row.id) else { return }
             if trackDrag == nil {
                 guard abs(event.translation.width) > abs(event.translation.height) else { return }
-                pausePlayback(); selectTrack(row, seekIfOutside: false)
+                pausePlayback(); selectTrack(row)
                 trackDrag = TrackDrag(id: row.id, start: min(project.duration, max(0, row.start)), end: min(project.duration, max(row.start, row.end)), leading: leading)
             }
             guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return }
@@ -2960,7 +2975,7 @@ struct EditorView: View {
                         guard layer.locked != true else { return }
                         if pipDragStart == nil {
                             pausePlayback()
-                            if let row = studioTracks.first(where: { $0.id == .pip(layer.id) }) { selectTrack(row, seekIfOutside: false) }
+                            if let row = studioTracks.first(where: { $0.id == .pip(layer.id) }) { selectTrack(row) }
                             pipDragStart = position
                         }
                         guard pipSelection == layer.id, let anchor = pipDragStart else { return }
@@ -2997,9 +3012,8 @@ struct EditorView: View {
                 Text(clip.duration.timeLabel).foregroundStyle(.white).font(.system(size: 9, weight: .medium, design: .monospaced)).padding(4).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4)).padding(5)
             }.overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? AppTheme.accent : .clear, lineWidth: 2))
                 .simultaneousGesture(TapGesture().onEnded {
-                    selectedClipID = clip.id
-                    selectedTrack = nil; pipSelection = nil; overlaySelection = nil
-                    activeTool = "자르기"; inspectorOpen = true
+                    guard canSelectTimelineClipByTap else { return }
+                    selectMainTimelineClip(clip)
                 })
                 .gesture(
                     LongPressGesture(minimumDuration: 0.28)
@@ -3023,8 +3037,7 @@ struct EditorView: View {
                 .accessibilityHint("탭하여 선택하고 길게 눌러 순서를 변경합니다.")
                 .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                 .accessibilityAction {
-                    selectedClipID = clip.id; selectedTrack = nil; pipSelection = nil; overlaySelection = nil
-                    activeTool = "자르기"; inspectorOpen = true
+                    selectMainTimelineClip(clip)
                 }
         }
         .overlay(alignment: .leading) {
@@ -3169,15 +3182,11 @@ struct EditorView: View {
                         }
                     }
                     project.shiftLayers(startingAt: clipStart(edited) + originalDuration, by: edited.duration - originalDuration)
-                    let target = clipStart(edited) + (leading ? 0 : max(0, edited.duration - 1.0 / 30.0))
-                    timelineViewportOffset += playhead - target
-                    playhead = target
                 }
                 trimUndoSnapshot = nil
-                if playhead > project.duration {
-                    timelineViewportOffset += playhead - project.duration
-                    playhead = project.duration
-                }
+                // 트림 미리보기의 임시 이동을 끝내고 기존 재생 위치를 복원합니다.
+                timelineViewportOffset = trimInitialViewportOffset
+                playhead = min(playhead, project.duration)
                 persist()
                 refreshPreview()
             })
@@ -6557,7 +6566,7 @@ struct EditorView: View {
                     .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
             }
             Text(inside ? "현재 위치의 음량을 지정하세요. 주황색 다이아몬드를 탭하면 기존 지점으로 이동합니다."
-                        : "타임라인의 오디오 파형을 탭해 재생 위치를 옮기세요.")
+                        : "시간 눈금을 탭하거나 타임라인을 좌우로 드래그해 오디오 구간으로 이동하세요.")
                 .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
             if let range, inside {
                 let sourceTime = range.sourceStart + range.sourceLength * range.fraction(at: playhead)
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index b859fde..d5edf27 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -949,6 +949,31 @@ final class ProjectModelTests: XCTestCase {
                                                TimelineAudioMarker(fraction: 0.75, value: 0.8)])
     }
 
+    func testTimelineKeyframeTapOnlyHitsVisibleDiamond() throws {
+        var cue = AudioCue(file: "a.m4a", label: "음악", start: 3, sourceStart: 4, length: 8, speed: 2)
+        cue.setVolumePoint(at: 4, value: 0.6)
+        cue.setVolumePoint(at: 6, value: 0.4)
+        cue.setVolumePoint(at: 10, value: 0.8)
+        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 20, projectDuration: 20))
+        let annotations = TimelineAudioAnnotations(cue: cue, range: range)
+        let slice = try XCTUnwrap(TimelineAudioSlice.make(start: 3, end: 7, center: 5,
+                                                         pixelsPerSecond: 50, viewportWidth: 100))
+        let size = CGSize(width: 100, height: 56)
+        let left = TimelineAudioMarker(fraction: 0.25, value: 0.4)
+        let right = TimelineAudioMarker(fraction: 0.75, value: 0.8)
+        let leftCenter = slice.markerCenter(left, in: size)
+        let rightCenter = slice.markerCenter(right, in: size)
+        XCTAssertEqual(leftCenter.x, 4, accuracy: 0.000001)
+        XCTAssertEqual(rightCenter.x, 96, accuracy: 0.000001)
+        XCTAssertEqual(annotations.keyframe(at: leftCenter, in: slice, size: size), left)
+        XCTAssertEqual(annotations.keyframe(at: rightCenter, in: slice, size: size), right)
+        // 같은 시간의 파형을 탭해도 다이아몬드에서 멀면 탐색하지 않습니다.
+        XCTAssertNil(annotations.keyframe(at: CGPoint(x: leftCenter.x, y: 5), in: slice, size: size))
+        XCTAssertNil(annotations.keyframe(at: CGPoint(x: 50, y: 28), in: slice, size: size))
+        XCTAssertNil(annotations.keyframe(at: slice.markerCenter(TimelineAudioMarker(fraction: 0, value: 0.6), in: size),
+                                         in: slice, size: size))
+    }
+
     func testTimelineTrackOrderUsesVariableRowHeights() {
         let pitches: [CGFloat] = [42, 108, 54, 42]
         XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 0, translation: 30, rowPitches: pitches), 0)
'''

def git(root: Path, *args: str, data: bytes | None = None):
    return subprocess.run(["git", "-C", str(root), *args], input=data,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main() -> int:
    parser = argparse.ArgumentParser(description="iOS 타임라인 클립 선택 및 커서 분리 패치")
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
                print("이미 원래 상태입니다." if args.reverse else "타임라인 클립 선택 및 커서 분리 패치가 이미 적용되어 있습니다.")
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
        print("타임라인 클립 선택 및 커서 분리 패치 복원 완료." if args.reverse else
              "타임라인 클립 선택 및 커서 분리 패치 완료.")
        print("git status --short 로 변경 파일을 확인하세요.")
        return 0
    except OSError as error:
        print(f"실행 오류: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
