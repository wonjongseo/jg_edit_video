#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video iOS 화면 전환 스튜디오 패치.
사용법: 저장소 루트에서 python3 patch_transition_studio.py
--check: 파일을 수정하지 않고 적용 가능 여부 확인
--reverse: 이 패치만 복원
--repo PATH: 다른 저장소 경로
--base canvas|remote: 기준 수동 선택
"""
import argparse
import json
import subprocess
import sys
from pathlib import Path

PATCHES = [
    ('canvas', '캔버스 스튜디오 패치 적용 상태', r'''diff --git a/ios/VideoEditApp.xcodeproj/project.pbxproj b/ios/VideoEditApp.xcodeproj/project.pbxproj
index 66d63acf66bb8817dd0742d70d4372d9a6270ea3..1045917e9f8e8596e40623bbdd74990d16913a0c 100644
--- a/ios/VideoEditApp.xcodeproj/project.pbxproj
+++ b/ios/VideoEditApp.xcodeproj/project.pbxproj
@@ -11,6 +11,7 @@
 		A00000000000000000000025 /* ColorFilters.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000025 /* ColorFilters.swift */; };
 		A00000000000000000000023 /* VideoEffectSampleCache.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000023 /* VideoEffectSampleCache.swift */; };
 		A00000000000000000000024 /* EffectSample.mp4 in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000024 /* EffectSample.mp4 */; };
+		A00000000000000000000029 /* TransitionSampleB.mp4 in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000029 /* TransitionSampleB.mp4 */; };
 		A00000000000000000000020 /* StickerPack.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000020 /* StickerPack.swift */; };
 		A00000000000000000000021 /* StickerPackArtwork.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000021 /* StickerPackArtwork.swift */; };
 		A00000000000000000000022 /* StickerPack.json in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000022 /* StickerPack.json */; };
@@ -45,6 +46,7 @@
 		B00000000000000000000025 /* ColorFilters.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ColorFilters.swift; sourceTree = "<group>"; };
 		B00000000000000000000023 /* VideoEffectSampleCache.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = VideoEffectSampleCache.swift; sourceTree = "<group>"; };
 		B00000000000000000000024 /* EffectSample.mp4 */ = {isa = PBXFileReference; lastKnownFileType = file.mp4; path = EffectSample.mp4; sourceTree = "<group>"; };
+		B00000000000000000000029 /* TransitionSampleB.mp4 */ = {isa = PBXFileReference; lastKnownFileType = file.mp4; path = TransitionSampleB.mp4; sourceTree = "<group>"; };
 		B00000000000000000000020 /* StickerPack.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPack.swift; sourceTree = "<group>"; };
 		B00000000000000000000021 /* StickerPackArtwork.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPackArtwork.swift; sourceTree = "<group>"; };
 		B00000000000000000000022 /* StickerPack.json */ = {isa = PBXFileReference; lastKnownFileType = text.json; path = StickerPack.json; sourceTree = "<group>"; };
@@ -88,6 +90,7 @@
 				ABCDEF000000000000000002,
 				B00000000000000000000022 /* StickerPack.json */,
 				B00000000000000000000024 /* EffectSample.mp4 */,
+				B00000000000000000000029 /* TransitionSampleB.mp4 */,
 			);
 			path = VideoEditApp;
 			sourceTree = "<group>";
@@ -231,6 +234,7 @@
 				ABCDEF000000000000000001,
 				A00000000000000000000022 /* StickerPack.json in Resources */,
 				A00000000000000000000024 /* EffectSample.mp4 in Resources */,
+				A00000000000000000000029 /* TransitionSampleB.mp4 in Resources */,
 			);
 			runOnlyForDeploymentPostprocessing = 0;
 		};
diff --git a/ios/VideoEditApp/Media/CompositionBuilder.swift b/ios/VideoEditApp/Media/CompositionBuilder.swift
index fd2c8113cfcd0682d263c2fe6adfe1046423b725..9a68aec87ee01dcf5a2d8ffc127102a6ed78afd7 100644
--- a/ios/VideoEditApp/Media/CompositionBuilder.swift
+++ b/ios/VideoEditApp/Media/CompositionBuilder.swift
@@ -9,6 +9,59 @@ struct CompositionResult {
 }
 
 enum CompositionBuilder {
+    // 영상 전환용 보조 트랙은 원래 비디오/오디오 트랙에 손대지 않습니다.
+    // 잘라낸 미디어를 노출하지 않도록 상대 클립의 첫/마지막 프레임을 해당 구간에 유지합니다.
+    @MainActor
+    private static func makeTransitionSpans(composition: AVMutableComposition, media: [TransitionTrackMedia],
+                                           timings: [TransitionTiming?]) async throws -> [FrameTransition] {
+        guard timings.contains(where: { ($0?.duration ?? 0) > 0.001 }) else { return [] }
+        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
+            throw ExportError.cannotCreateTrack
+        }
+        var result: [FrameTransition] = []
+        var previousEnd = CMTime.zero
+        for (index, timing) in timings.enumerated() {
+            try Task.checkCancellation()
+            guard let timing, index+1 < media.count else { continue }
+            let left = media[index], right = media[index+1], cut = right.range.start
+            let from = CMTimeMaximum(previousEnd, CMTimeMaximum(left.range.start, cut - CMTime(seconds: timing.before, preferredTimescale: 600)))
+            let to = CMTimeMinimum(right.range.end, cut + CMTime(seconds: timing.after, preferredTimescale: 600))
+            let hasBefore = from < cut, hasAfter = cut < to
+            if hasBefore {
+                let range = CMTimeRange(start: from, end: cut)
+                let other = try await heldTransitionPlane(right, at: range, first: true, track: track)
+                result.append(FrameTransition(range: range, other: other, kind: timing.kind,
+                                              primaryIsIncoming: false, progressFrom: 0, progressTo: hasAfter ? 0.5 : 1))
+            }
+            if hasAfter {
+                let range = CMTimeRange(start: cut, end: to)
+                let other = try await heldTransitionPlane(left, at: range, first: false, track: track)
+                result.append(FrameTransition(range: range, other: other, kind: timing.kind,
+                                              primaryIsIncoming: true, progressFrom: hasBefore ? 0.5 : 0, progressTo: 1))
+            }
+            if hasBefore || hasAfter { previousEnd = to }
+        }
+        return result
+    }
+
+    @MainActor
+    private static func heldTransitionPlane(_ media: TransitionTrackMedia, at range: CMTimeRange, first: Bool,
+                                            track: AVMutableCompositionTrack) async throws -> FramePlane {
+        let base = media.plane
+        let frame = (try? await media.source.load(.minFrameDuration)) ?? CMTime(value: 1, timescale: 30)
+        let nativeFrame = frame.seconds.isFinite && frame.seconds > 0 ? frame : CMTime(value: 1, timescale: 30)
+        let amount = CMTimeMinimum(base.sourceRange.duration, nativeFrame)
+        let start = first ? base.sourceRange.start : base.sourceRange.end - amount
+        let source = CMTimeRange(start: start, duration: amount)
+        try track.insertTimeRange(source, of: media.source, at: range.start)
+        track.scaleTimeRange(CMTimeRange(start: range.start, duration: amount), toDuration: range.duration)
+        return FramePlane(track: track.trackID, transform: base.transform, clip: base.clip, start: range.start.seconds,
+                          sourceURL: base.sourceURL, sourceRange: source, sourceSize: base.sourceSize,
+                          backgroundImage: base.backgroundImage, lut: base.lut, rgbCurveData: base.rgbCurveData, hslData: base.hslData,
+                          sourcePlaybackRate: amount.seconds / max(0.001, range.duration.seconds),
+                          effectLocalTime: first ? 0 : max(0, base.clip.duration - 1.0/600))
+    }
+
     static func validatedClips(_ clips: [EditClip]) throws -> [EditClip] {
         guard !clips.isEmpty else { throw ExportError.noClips }
         for clip in clips {
@@ -71,11 +124,12 @@ enum CompositionBuilder {
 
         let audioParameters = AVMutableAudioMixInputParameters(track: audioTrack)
         var planes: [CMPersistentTrackID: [FramePlane]] = [:]
+        var transitionMedia: [TransitionTrackMedia] = []
         var linkedOriginalAudio: [AudioCue] = []
         var cursor = CMTime.zero
         var instructions: [AVMutableVideoCompositionInstruction] = []
 
-        for (clipIndex, clip) in usableClips.enumerated() {
+        for clip in usableClips {
             try Task.checkCancellation()
             let url = library.mediaURL(for: clip, projectID: project.id)
             guard FileManager.default.fileExists(atPath: url.path) else {
@@ -136,12 +190,6 @@ enum CompositionBuilder {
                 .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
 
             let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
-            let previous = clipIndex > 0 ? usableClips[clipIndex - 1] : nil
-            let incoming = previous?.transitionTarget == clip.id ? previous?.transitionOut : nil
-            let next = clipIndex + 1 < usableClips.count ? usableClips[clipIndex + 1] : nil
-            let outgoing = clip.transitionTarget == next?.id ? clip.transitionOut : nil
-            let inDuration = incoming == nil ? 0 : min(max(0, previous?.transitionAfter ?? (min(previous?.transitionDuration ?? 0.6, clip.duration, previous?.duration ?? 0) / 2)), clip.duration)
-            let outDuration = outgoing == nil ? 0 : min(max(0, clip.transitionBefore ?? (min(clip.transitionDuration ?? 0.6, clip.duration, next?.duration ?? 0) / 2)), clip.duration)
             var backgroundImage: CIImage?
             if clip.backdrop == "image", let name = clip.backgroundFile {
                 let url = library.projectFile(name, projectID: project.id)
@@ -156,7 +204,10 @@ enum CompositionBuilder {
                 guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(name) }
                 return try CubeLUT.parse(Data(contentsOf: url))
             }
-            planes[videoTrack.trackID, default: []].append(FramePlane(track: videoTrack.trackID, transform: transform, clip: clip, start: cursor.seconds, sourceURL: url, sourceRange: sourceRange, sourceSize: naturalSize, backgroundImage: backgroundImage, lut: lut, rgbCurveData: clip.rgbCurves?.cube(), hslData: clip.hslAdjustments?.cube(), incomingTransition: incoming, outgoingTransition: outgoing, inDuration: inDuration, outDuration: outDuration))
+            let plane = FramePlane(track: videoTrack.trackID, transform: transform, clip: clip, start: cursor.seconds, sourceURL: url, sourceRange: sourceRange, sourceSize: naturalSize, backgroundImage: backgroundImage, lut: lut, rgbCurveData: clip.rgbCurves?.cube(), hslData: clip.hslAdjustments?.cube())
+            planes[videoTrack.trackID, default: []].append(plane)
+            transitionMedia.append(TransitionTrackMedia(source: sourceVideo, plane: plane,
+                                                        range: CMTimeRange(start: cursor, duration: outputDuration)))
             layerInstruction.setTransform(transform, at: cursor)
             let tint: CGColor?
             switch clip.tintFilter {
@@ -205,6 +256,8 @@ enum CompositionBuilder {
             cursor = CMTimeAdd(cursor, outputDuration)
         }
 
+        let transitionSpans = try await makeTransitionSpans(composition: composition, media: transitionMedia,
+                                                              timings: TransitionTiming.resolved(usableClips))
         var pipAudio: [AVAudioMixInputParameters] = []
         var pipLayers: [(range: CMTimeRange, instruction: AVMutableVideoCompositionLayerInstruction)] = []
         for (index, layer) in (project.videoLayers ?? []).enumerated() {
@@ -280,7 +333,7 @@ enum CompositionBuilder {
                 let end = CMTimeRangeGetEnd(base.timeRange)
                 let edges = ([start, end] + pipLayers.flatMap { [$0.range.start, CMTimeRangeGetEnd($0.range)] })
                     .filter { $0 >= start && $0 <= end }.sorted()
-                return zip(edges, edges.dropFirst()).compactMap { from, to in
+                return zip(edges, edges.dropFirst()).compactMap { from, to -> AVMutableVideoCompositionInstruction? in
                     guard from < to else { return nil }
                     let part = AVMutableVideoCompositionInstruction()
                     part.timeRange = CMTimeRange(start: from, end: to)
@@ -318,16 +371,23 @@ enum CompositionBuilder {
             || (project.videoLayers ?? []).contains { $0.circleMask == true || $0.greenScreen == true || $0.motion != nil }
         if needsEffects {
             videoComposition.customVideoCompositorClass = FrameCompositor.self
-            videoComposition.instructions = try instructions.map { part in
-                let start = part.timeRange.start.seconds
-                let active = part.layerInstructions.reversed().compactMap { layer in
-                    planes[layer.trackID]?.last(where: { $0.start <= start + 0.0000001 })
-                }
-                // 커스텀 합성은 원본 영상 트랙이 반드시 있어야 합니다.
-                guard active.contains(where: { $0.pip == nil }) else {
-                    throw CompositionError.missingCompositionFrame(start)
+            videoComposition.instructions = try instructions.flatMap { part -> [FrameInstruction] in
+                let range = part.timeRange
+                let edges = ([range.start, range.end] + transitionSpans.flatMap { [$0.range.start, $0.range.end] })
+                    .filter { $0 >= range.start && $0 <= range.end }.sorted()
+                return try zip(edges, edges.dropFirst()).compactMap { from, to -> FrameInstruction? in
+                    guard from < to else { return nil }
+                    let start = from.seconds
+                    let active = part.layerInstructions.reversed().compactMap { layer in
+                        planes[layer.trackID]?.last(where: { $0.start <= start + 0.0000001 })
+                    }
+                    guard active.contains(where: { $0.pip == nil }) else {
+                        throw CompositionError.missingCompositionFrame(start)
+                    }
+                    let transition = transitionSpans.first { CMTimeRangeContainsTime($0.range, time: from) }
+                    return FrameInstruction(range: CMTimeRange(start: from, end: to), planes: active,
+                                            artwork: artwork, duration: cursor.seconds, transition: transition)
                 }
-                return FrameInstruction(range: part.timeRange, planes: active, artwork: artwork, duration: cursor.seconds)
             }
         } else {
             videoComposition.instructions = instructions
@@ -525,10 +585,28 @@ private struct FramePlane {
     var lut: CubeLUT? = nil
     var rgbCurveData: Data? = nil
     var hslData: Data? = nil
-    var incomingTransition: String? = nil
-    var outgoingTransition: String? = nil
-    var inDuration: Double = 0
-    var outDuration: Double = 0
+    var sourcePlaybackRate: Double? = nil
+    var effectLocalTime: Double? = nil
+}
+
+private struct TransitionTrackMedia {
+    let source: AVAssetTrack
+    let plane: FramePlane
+    let range: CMTimeRange
+}
+
+private struct FrameTransition {
+    let range: CMTimeRange
+    let other: FramePlane
+    let kind: String
+    let primaryIsIncoming: Bool
+    let progressFrom: Double
+    let progressTo: Double
+
+    func progress(at time: Double) -> Double {
+        let fraction = min(1,max(0,(time-range.start.seconds)/max(0.001,range.duration.seconds)))
+        return progressFrom + (progressTo-progressFrom)*fraction
+    }
 }
 
 private struct FrameArtwork {
@@ -545,12 +623,173 @@ private final class FrameInstruction: NSObject, AVVideoCompositionInstructionPro
     var enablePostProcessing: Bool { true }
     var containsTweening: Bool { true }
     var passthroughTrackID: CMPersistentTrackID { kCMPersistentTrackID_Invalid }
-    var requiredSourceTrackIDs: [NSValue]? { planes.map { NSNumber(value: $0.track) } }
-    init(range: CMTimeRange, planes: [FramePlane], artwork: [FrameArtwork], duration: Double) {
+    let transition: FrameTransition?
+    var allPlanes: [FramePlane] { planes + (transition.map { [$0.other] } ?? []) }
+    var requiredSourceTrackIDs: [NSValue]? { allPlanes.map { NSNumber(value: $0.track) } }
+    init(range: CMTimeRange, planes: [FramePlane], artwork: [FrameArtwork], duration: Double,
+         transition: FrameTransition? = nil) {
         timeRange = range
         self.planes = planes
         self.artwork = artwork
         self.duration = duration
+        self.transition = transition
+    }
+}
+
+// 실제 합성과 샘플 목록에서 같은 두 프레임 전환 함수를 사용합니다.
+enum TransitionRenderer {
+    static func render(_ kind: String, from a: CIImage, to b: CIImage, bounds: CGRect, progress: Double) -> CIImage {
+        guard progress.isFinite, bounds.width > 0, bounds.height > 0 else { return a.cropped(to: bounds) }
+        let p = CGFloat(min(1,max(0,progress)))
+        if p <= 0 { return a.cropped(to: bounds) }
+        if p >= 1 { return b.cropped(to: bounds) }
+        let t = p * p * (3 - 2 * p)
+        let peak = sin(p * .pi)
+        let w = bounds.width, h = bounds.height
+        let center = CIVector(x: bounds.midX, y: bounds.midY)
+
+        func solid(_ color: CIColor) -> CIImage { CIImage(color: color).cropped(to: bounds) }
+        func maskBlend(_ foreground: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
+            foreground.applyingFilter("CIBlendWithMask", parameters: [
+                kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
+            ]).cropped(to: bounds)
+        }
+        func blend(_ first: CIImage, _ second: CIImage, _ amount: CGFloat) -> CIImage {
+            let value = min(1,max(0,amount))
+            return maskBlend(second, over: first, mask: solid(CIColor(red: value, green: value, blue: value)))
+        }
+        func moved(_ image: CIImage, x: CGFloat, y: CGFloat) -> CIImage {
+            image.transformed(by: CGAffineTransform(translationX: x, y: y))
+        }
+        func transformed(_ image: CIImage, scale: CGFloat, angle: CGFloat = 0) -> CIImage {
+            image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY)
+                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
+                .concatenating(CGAffineTransform(rotationAngle: angle))
+                .concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY)))
+        }
+        func rectMask(_ rect: CGRect) -> CIImage {
+            solid(.white).cropped(to: rect.intersection(bounds)).composited(over: solid(.black)).cropped(to: bounds)
+        }
+        func reveal(_ rect: CGRect) -> CIImage { maskBlend(b, over: a, mask: rectMask(rect)) }
+        func gradientMask(_ point0: CIVector, _ point1: CIVector) -> CIImage? {
+            CIFilter(name: "CILinearGradient", parameters: ["inputPoint0":point0,"inputPoint1":point1,
+                "inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage?.cropped(to: bounds)
+        }
+        func effect(_ image: CIImage, _ name: String, _ params: [String: Any]) -> CIImage {
+            image.clampedToExtent().applyingFilter(name, parameters: params).cropped(to: bounds)
+        }
+        func direction(_ id: String) -> CGPoint {
+            if id.hasSuffix("diagonal") { return CGPoint(x: -w, y: h) }
+            if id.hasSuffix("left") { return CGPoint(x: -w,y: 0) }
+            if id.hasSuffix("right") { return CGPoint(x: w,y: 0) }
+            if id.hasSuffix("up") { return CGPoint(x: 0,y: h) }
+            return CGPoint(x: 0,y: -h)
+        }
+        if kind.hasPrefix("slide_") || kind.hasPrefix("cover_") || kind.hasPrefix("reveal_") {
+            let d = direction(kind)
+            let old = moved(a, x: d.x * t, y: d.y * t)
+            let new = moved(b, x: -d.x * (1-t), y: -d.y * (1-t))
+            if kind.hasPrefix("cover_") { return new.composited(over: a).cropped(to: bounds) }
+            if kind.hasPrefix("reveal_") { return old.composited(over: b).cropped(to: bounds) }
+            // 대각선 이동의 빈 모서리도 검정 대신 다음 장면으로 채웁니다.
+            return new.composited(over: old.composited(over: b)).cropped(to: bounds)
+        }
+        switch kind {
+        case "fade_black", "fade_white", "fade_gray":
+            let color: CIColor = kind == "fade_black" ? .black : (kind == "fade_white" ? .white : CIColor(red: 0.5,green: 0.5,blue: 0.5))
+            let middle = solid(color)
+            return p < 0.5 ? blend(a,middle,p*2) : blend(middle,b,(p-0.5)*2)
+        case "flash", "soft_flash", "film_burn":
+            let light: CIColor = kind == "film_burn" ? CIColor(red: 1, green: 0.68, blue: 0.28) : .white
+            let amount = kind == "flash" ? pow(peak, 10) : (kind == "film_burn" ? pow(peak,3)*0.72 : peak*0.55)
+            return blend(blend(a,b,t),solid(light),amount)
+        case "wipe": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w*t,height: h))
+        case "wipe_right": return reveal(CGRect(x: bounds.maxX-w*t,y: bounds.minY,width: w*t,height: h))
+        case "wipe_up": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w,height: h*t))
+        case "wipe_down": return reveal(CGRect(x: bounds.minX,y: bounds.maxY-h*t,width: w,height: h*t))
+        case "split_horizontal": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.minY,width: w*t,height: h))
+        case "split_vertical": return reveal(CGRect(x: bounds.minX,y: bounds.midY-h*t/2,width: w,height: h*t))
+        case "box_open": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.midY-h*t/2,width: w*t,height: h*t))
+        case "wipe_soft", "wipe_diagonal":
+            let soft = max(1, w * (kind == "wipe_soft" ? 0.14 : 0.014))
+            let diagonal: CGFloat = kind == "wipe_diagonal" ? 1 : 0
+            let span = w + h * diagonal
+            let edge = bounds.minX + t * (span + soft) - soft/2
+            let start = CIVector(x: edge-soft/2,y: bounds.minY)
+            let end = CIVector(x: edge+soft/2,y: bounds.minY + soft*diagonal)
+            if let mask = gradientMask(start,end) { return maskBlend(b,over:a,mask:mask) }
+            return blend(a,b,t)
+        case "iris_open","iris_close":
+            let radius = hypot(w,h)/2
+            let r = max(0, radius * (kind == "iris_open" ? t : 1-t))
+            let edge = max(1, min(w,h)/100)
+            let first: CIColor = kind == "iris_open" ? .white : .black
+            let last: CIColor = kind == "iris_open" ? .black : .white
+            if let mask = CIFilter(name: "CIRadialGradient", parameters: [
+                "inputCenter":center,"inputRadius0":max(0,r-edge),"inputRadius1":r+edge,
+                "inputColor0":first,"inputColor1":last])?.outputImage {
+                return maskBlend(b,over:a,mask:mask.cropped(to:bounds))
+            }
+            return blend(a,b,t)
+        case "diamond":
+            let side = (w+h) / sqrt(2) * t
+            let square = CIImage(color: .white).cropped(to: CGRect(x: -side/2,y: -side/2,width: side,height: side))
+                .transformed(by: CGAffineTransform(rotationAngle: .pi/4).concatenating(CGAffineTransform(translationX: bounds.midX,y: bounds.midY)))
+            return maskBlend(b,over:a,mask:square.composited(over:solid(.black)).cropped(to:bounds))
+        case "blinds_vertical","blinds_horizontal","checker":
+            let columns = kind == "blinds_horizontal" ? 1 : (kind == "checker" ? 6 : 10)
+            let rows = kind == "blinds_vertical" ? 1 : (kind == "checker" ? 4 : 10)
+            let cellW = w/CGFloat(columns), cellH = h/CGFloat(rows)
+            var output = a
+            for row in 0..<rows {
+                for col in 0..<columns {
+                    let x = bounds.minX + CGFloat(col)*cellW, y = bounds.minY + CGFloat(row)*cellH
+                    let amount = kind == "checker" ? min(1,max(0,t*1.4 - ((row+col)%2 == 0 ? 0 : 0.4))) : t
+                    let rect = CGRect(x: x,y: y,width: cellW*(kind == "blinds_horizontal" ? 1 : amount),
+                                      height: cellH*(kind == "blinds_vertical" ? 1 : kind == "checker" ? amount : t))
+                    if rect.width > 0, rect.height > 0 { output = b.cropped(to:rect).composited(over:output) }
+                }
+            }
+            return output.cropped(to:bounds)
+        case "zoom","zoom_out","zoom_cross","spin","spin_reverse","spin_zoom":
+            let base = blend(a,b,t)
+            if kind == "zoom" {
+                return blend(transformed(a,scale:1+0.35*t).composited(over:base), transformed(b,scale:0.65+0.35*t).composited(over:base),t)
+            }
+            if kind == "zoom_out" {
+                return blend(transformed(a,scale:1-0.28*t).composited(over:base),transformed(b,scale:1+0.55*(1-t)).composited(over:base),t)
+            }
+            if kind == "zoom_cross" {
+                return blend(transformed(a,scale:1+0.8*t).composited(over:base),transformed(b,scale:1+0.8*(1-t)).composited(over:base),t)
+            }
+            let sign: CGFloat = kind == "spin_reverse" ? -1 : 1
+            let angle = kind == "spin_zoom" ? CGFloat.pi : CGFloat.pi/2
+            let scale = 1 + 0.6*peak
+            let old = transformed(a,scale:scale,angle:sign*angle*t).composited(over:base)
+            let new = transformed(b,scale:scale,angle:-sign*angle*(1-t)).composited(over:base)
+            return blend(old,new,t)
+        case "blur","motion_blur_x","motion_blur_y","pixel","ripple","shake","glitch":
+            let base = blend(a,b,t)
+            let radius = max(1,min(w,h)*0.075*peak)
+            if kind == "blur" { return effect(base,"CIGaussianBlur",[kCIInputRadiusKey:radius]) }
+            if kind.hasPrefix("motion_blur") {
+                return effect(base,"CIMotionBlur",[kCIInputRadiusKey:radius*1.7,"inputAngle":kind == "motion_blur_x" ? 0.0 : Double.pi/2])
+            }
+            if kind == "pixel" { return effect(base,"CIPixellate",["inputCenter":center,"inputScale":1+radius]) }
+            if kind == "ripple" {
+                return effect(base,"CIBumpDistortion",["inputCenter":center,"inputRadius":hypot(w,h)*0.6,"inputScale":0.7*peak])
+            }
+            let shift = sin(p * .pi * 19)*w*0.045*peak
+            let vertical = cos(p * .pi * 15)*h*0.025*peak
+            let shaken = moved(transformed(base,scale:1+0.14*peak),x:shift,y:vertical).composited(over:base)
+            if kind == "shake" { return shaken.cropped(to:bounds) }
+            let red = moved(shaken.applyingFilter("CIColorMatrix",parameters:[
+                "inputGVector":CIVector(x:0,y:0,z:0,w:0),"inputBVector":CIVector(x:0,y:0,z:0,w:0)]), x:radius*0.5,y:0)
+            let cyan = shaken.applyingFilter("CIColorMatrix",parameters:["inputRVector":CIVector(x:0,y:0,z:0,w:0)])
+            let rgb = red.applyingFilter("CIAdditionCompositing",parameters:[kCIInputBackgroundImageKey:cyan]).cropped(to:bounds)
+            return blend(shaken,rgb,peak*0.75)
+        default: return blend(a,b,t)
+        }
     }
 }
 
@@ -1206,124 +1445,108 @@ private enum FrameRenderPipeline {
         return image.transformed(by: transform).cropped(to: CGRect(origin: .zero, size: size))
     }
 
+    private static func preparedImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
+                                      colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip]) -> CIImage {
+        // AVFoundation과 AVAssetImageGenerator는 원본보다 작은 버퍼를 반환할 수 있습니다.
+        // transform을 계산한 트랙의 naturalSize 좌표계로 먼저 맞춥니다.
+        var image = normalize(source, to: plane.sourceSize)
+        let sourceBounds = image.extent
+        if let cube = plane.chromaData {
+            image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
+        }
+        if let override = colorOverrides[plane.clip.id] {
+            image = ColorFilterRenderer.render(override.grade, image: image, bounds: sourceBounds,
+                                               lut: override.lut, hslData: override.hsl, curveData: override.curve)
+        } else {
+            image = ColorFilterRenderer.render(ClipColorGrade(plane.clip), image: image, bounds: sourceBounds,
+                                               lut: plane.lut, hslData: plane.hslData, curveData: plane.rgbCurveData)
+        }
+        let localTime = plane.effectLocalTime ?? max(0, time - plane.start)
+        for activeEffect in plane.clip.allEffects {
+            let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
+            let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
+            guard localTime >= effectStart, localTime < effectEnd, activeEffect.intensity > 0 else { continue }
+            image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
+                                              time: localTime - effectStart, duration: effectEnd - effectStart,
+                                              intensity: activeEffect.intensity, timelineTime: time)
+        }
+        image = image.cropped(to: sourceBounds)
+        let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
+        let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
+        let canvasClip = canvasOverrides[plane.clip.id] ?? plane.clip
+        var transform = plane.transform
+        if plane.pip == nil, canvasOverrides[plane.clip.id] != nil {
+            let box = CGRect(origin: .zero, size: plane.sourceSize).applying(transform).standardized
+            if box.width > 0, box.height > 0 {
+                let rect = CanvasPlacement.rect(source: box.size, canvas: bounds.size, clip: canvasClip)
+                let factor = rect.width / box.width
+                transform = transform.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
+                    .concatenating(CGAffineTransform(scaleX: factor, y: factor))
+                    .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
+            }
+        }
+        image = image.transformed(by: flipSource.concatenating(transform).concatenating(flipCanvas))
+        return image
+    }
+
+    private static func mainImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
+                                  colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip]) -> CIImage {
+        var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
+                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
+        let clip = canvasOverrides[plane.clip.id] ?? plane.clip
+        let output = CanvasBackgroundRenderer.render(CanvasBackdrop.parse(clip.backdrop), source: image,
+                                                       photo: plane.backgroundImage, bounds: bounds, legacy: clip.backdrop)
+        if plane.clip.fadeIn == true {
+            let local = plane.effectLocalTime ?? max(0,time-plane.start)
+            let alpha = min(1,max(0,local/max(0.001,min(0.5,plane.clip.duration))))
+            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: alpha)])
+        }
+        return image.composited(over: output).cropped(to: bounds)
+    }
+
     static func render(scene: FrameInstruction, time: Double, bounds: CGRect,
                        colorOverrides: [UUID: ResolvedPreviewColor] = [:], canvasOverrides: [UUID: EditClip] = [:], sourceImage: (FramePlane) -> CIImage?) throws -> CIImage {
         guard let main = scene.planes.first(where: { $0.pip == nil }),
               let mainFrame = sourceImage(main) else {
             throw CompositionError.missingCompositionFrame(time)
         }
-        var output = CIImage(color: .black).cropped(to: bounds)
+        var output = mainImage(mainFrame, plane: main, time: time, bounds: bounds,
+                               colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
+        if let transition = scene.transition, let source = sourceImage(transition.other) {
+            let other = mainImage(source, plane: transition.other, time: time, bounds: bounds,
+                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
+            output = TransitionRenderer.render(transition.kind,
+                from: transition.primaryIsIncoming ? other : output,
+                to: transition.primaryIsIncoming ? output : other,
+                bounds: bounds, progress: transition.progress(at: time))
+        }
+        // PIP/자막/스티커는 전환된 메인 영상 위에 그대로 합성합니다.
         for plane in scene.planes {
-            guard let source = plane.track == main.track ? mainFrame : sourceImage(plane) else { continue }
-            // AVFoundation과 AVAssetImageGenerator는 원본보다 작은 버퍼를 반환할 수 있습니다.
-            // transform을 계산한 트랙의 naturalSize 좌표계로 먼저 맞춥니다.
-            var image = normalize(source, to: plane.sourceSize)
-            let sourceBounds = image.extent
-            if let cube = plane.chromaData {
-                image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
-            }
-            if let override = colorOverrides[plane.clip.id] {
-                image = ColorFilterRenderer.render(override.grade, image: image, bounds: sourceBounds,
-                                                   lut: override.lut, hslData: override.hsl, curveData: override.curve)
-            } else {
-                image = ColorFilterRenderer.render(ClipColorGrade(plane.clip), image: image, bounds: sourceBounds,
-                                                   lut: plane.lut, hslData: plane.hslData, curveData: plane.rgbCurveData)
+            guard let pip = plane.pip, let source = sourceImage(plane) else { continue }
+            var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
+                                      colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
+            let box = image.extent
+            let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
+            let pos = MotionPoint.position(pip.motion, at: time - pip.start, fallback: normalized)
+            if let sourceMask = plane.maskImage, box.width > 0, box.height > 0 {
+                let maskBox: CGRect
+                if pip.maskShape == nil && pip.circleMask == true {
+                    let side = min(box.width, box.height)
+                    maskBox = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
+                } else { maskBox = box }
+                let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: maskBox.width / sourceMask.extent.width, y: maskBox.height / sourceMask.extent.height)
+                    .concatenating(CGAffineTransform(translationX: maskBox.minX, y: maskBox.minY)))
+                image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
             }
-            let localTime = max(0, time - plane.start)
-            for activeEffect in plane.clip.allEffects {
-                let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
-                let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
-                guard localTime >= effectStart, localTime < effectEnd, activeEffect.intensity > 0 else { continue }
-                image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
-                                                  time: localTime - effectStart, duration: effectEnd - effectStart,
-                                                  intensity: activeEffect.intensity, timelineTime: time)
-            }
-            image = image.cropped(to: sourceBounds)
-            let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
-            let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
-            let canvasClip = canvasOverrides[plane.clip.id] ?? plane.clip
-            var transform = plane.transform
-            if plane.pip == nil, canvasOverrides[plane.clip.id] != nil {
-                let box = CGRect(origin: .zero, size: plane.sourceSize).applying(transform).standardized
-                if box.width > 0, box.height > 0 {
-                    let rect = CanvasPlacement.rect(source: box.size, canvas: bounds.size, clip: canvasClip)
-                    let factor = rect.width / box.width
-                    transform = transform.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
-                        .concatenating(CGAffineTransform(scaleX: factor, y: factor))
-                        .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
-                }
-            }
-            image = image.transformed(by: flipSource.concatenating(transform).concatenating(flipCanvas))
-            if let pip = plane.pip {
-                let box = image.extent
-                let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
-                let pos = MotionPoint.position(pip.motion, at: time - pip.start, fallback: normalized)
-                if let sourceMask = plane.maskImage, box.width > 0, box.height > 0 {
-                    let maskBox: CGRect
-                    if pip.maskShape == nil && pip.circleMask == true {
-                        let side = min(box.width, box.height)
-                        maskBox = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
-                    } else { maskBox = box }
-                    let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: maskBox.width / sourceMask.extent.width, y: maskBox.height / sourceMask.extent.height)
-                        .concatenating(CGAffineTransform(translationX: maskBox.minX, y: maskBox.minY)))
-                    image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
-                }
-                let angle = -pip.rotation(at: time) * .pi / 180
-                let scale = pip.scale(at: time) / pip.safeScale
-                image = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
-                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
-                    .concatenating(CGAffineTransform(rotationAngle: angle))
-                    .concatenating(CGAffineTransform(translationX: pos.x * bounds.width, y: (1-pos.y) * bounds.height)))
-                if pip.opacity(at: time) < 1 {
-                    let alpha = CGFloat(pip.opacity(at: time))
-                    image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
-                }
-            } else {
-                output = CanvasBackgroundRenderer.render(CanvasBackdrop.parse(canvasClip.backdrop),
-                                                         source: image, photo: plane.backgroundImage, bounds: bounds, legacy: canvasClip.backdrop)
-            }
-            if plane.pip == nil {
-                let local = max(0, time - plane.start)
-                let remaining = max(0, plane.clip.duration - local)
-                let isIncoming = plane.inDuration > 0 && local < plane.inDuration
-                let isOutgoing = plane.outDuration > 0 && remaining < plane.outDuration
-                let kind = isIncoming ? plane.incomingTransition : (isOutgoing ? plane.outgoingTransition : nil)
-                let progress = isIncoming ? min(1, local / max(0.001, plane.inDuration)) : min(1, remaining / max(0.001, plane.outDuration))
-                if let kind {
-                    switch kind {
-                    case "fade_black", "fade_white":
-                        output = CIImage(color: kind == "fade_white" ? .white : .black).cropped(to: bounds)
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    case "slide_left", "slide_right":
-                        let sign: CGFloat = kind == "slide_left" ? -1 : 1
-                        let direction: CGFloat = isIncoming ? -sign : sign
-                        image = image.transformed(by: CGAffineTransform(translationX: direction * bounds.width * (1 - progress), y: 0))
-                    case "slide_up", "slide_down":
-                        let sign: CGFloat = kind == "slide_up" ? 1 : -1
-                        let direction: CGFloat = isIncoming ? -sign : sign
-                        image = image.transformed(by: CGAffineTransform(translationX: 0, y: direction * bounds.height * (1 - progress)))
-                    case "blur":
-                        image = image.clampedToExtent().applyingGaussianBlur(sigma: bounds.width * 0.035 * (1 - progress)).cropped(to: bounds)
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    case "spin":
-                        let angle = (isIncoming ? -1.0 : 1.0) * (1 - progress) * Double.pi / 2
-                        image = image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY).rotated(by: angle).translatedBy(x: bounds.midX, y: bounds.midY))
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    case "wipe":
-                        let visibleWidth = bounds.width * progress
-                        let x = isIncoming ? bounds.minX : bounds.maxX - visibleWidth
-                        image = image.cropped(to: CGRect(x: x, y: bounds.minY, width: visibleWidth, height: bounds.height))
-                    case "zoom":
-                        let zoom = isIncoming ? 0.65 + 0.35 * progress : 1 + 0.35 * (1 - progress)
-                        image = image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: bounds.midX, y: bounds.midY))
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    default: break
-                    }
-                }
-            }
-            if plane.clip.fadeIn == true && plane.pip == nil {
-                let alpha = min(1,max(0,(time-plane.start)/min(0.5,plane.clip.duration)))
-                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: alpha)])
+            let angle = -pip.rotation(at: time) * .pi / 180
+            let scale = pip.scale(at: time) / pip.safeScale
+            image = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
+                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
+                .concatenating(CGAffineTransform(rotationAngle: angle))
+                .concatenating(CGAffineTransform(translationX: pos.x * bounds.width, y: (1-pos.y) * bounds.height)))
+            if pip.opacity(at: time) < 1 {
+                let alpha = CGFloat(pip.opacity(at: time))
+                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
             }
             let blendFilters = ["multiply": "CIMultiplyBlendMode", "screen": "CIScreenBlendMode",
                                 "overlay": "CIOverlayBlendMode", "softLight": "CISoftLightBlendMode",
@@ -1388,12 +1611,12 @@ actor EditorPausedFrameRenderer {
             CMTimeRangeContainsTime($0.timeRange, time: target)
         }) else { throw CompositionError.missingCompositionFrame(time) }
         var sources: [CMPersistentTrackID: CGImage] = [:]
-        for plane in scene.planes {
+        for plane in scene.allPlanes {
             try Task.checkCancellation()
             let elapsed = max(0, target.seconds - plane.start)
-            let speed = min(2, max(0.25, plane.clip.speed))
+            let speed = plane.sourcePlaybackRate ?? min(2, max(0.25, plane.clip.speed))
             let duration = plane.sourceRange.duration.seconds
-            let sourceSeconds = plane.sourceRange.start.seconds + min(max(0, duration - 1.0 / 600), elapsed * speed)
+            let sourceSeconds = plane.sourceRange.start.seconds + (plane.effectLocalTime != nil ? 0 : min(max(0, duration - 1.0 / 600), elapsed * speed))
             let sourceTime = CMTime(seconds: sourceSeconds, preferredTimescale: 600)
             let key = "\(plane.sourceURL.path)|\(sourceTime.value)" as NSString
             let frame: CGImage
@@ -1413,7 +1636,7 @@ actor EditorPausedFrameRenderer {
         try Task.checkCancellation()
         let bounds = CGRect(origin: .zero, size: videoComposition.renderSize)
         var resolved: [UUID: ResolvedPreviewColor] = [:]
-        for plane in scene.planes {
+        for plane in scene.allPlanes {
             if let override = colorOverrides[plane.clip.id] { resolved[plane.clip.id] = try ResolvedPreviewColor(override) }
         }
         let result = try FrameRenderPipeline.render(scene: scene, time: target.seconds, bounds: bounds, colorOverrides: resolved, canvasOverrides: canvasOverrides) { plane in
diff --git a/ios/VideoEditApp/Media/VideoEffectSampleCache.swift b/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
index eb307a3a0489585008b7bd406bf12eca828d6905..dc3adf76e101c453d52aff83a6e8457718f44365 100644
--- a/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
+++ b/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
@@ -139,3 +139,78 @@ actor VideoEffectSampleCache {
         return preview
     }
 }
+
+// 두 개의 자체 제작 영상으로 모든 전환을 같은 렌더러에서 미리 봅니다.
+actor TransitionSampleCache {
+    static let shared = TransitionSampleCache()
+    static let secondSampleURL = Bundle.main.url(forResource: "TransitionSampleB", withExtension: "mp4")
+    private let context = CIContext(options: [.cacheIntermediates: false])
+    private final class Box {
+        let preview: VideoEffectSampleCache.Preview
+        init(_ preview: VideoEffectSampleCache.Preview) { self.preview = preview }
+    }
+    private let cache = NSCache<NSString, Box>()
+    private var framesTask: Task<([CGImage],[CGImage]),Error>?
+    private enum SampleError: Error { case missingVideo, missingFrame }
+
+    init() {
+        cache.totalCostLimit = 28 * 1024 * 1024
+        cache.countLimit = 35
+    }
+
+    private func originals() async throws -> ([CGImage],[CGImage]) {
+        if let framesTask { return try await framesTask.value }
+        let task = Task.detached(priority: .utility) { () async throws -> ([CGImage],[CGImage]) in
+            guard let a = VideoEffectSampleCache.sampleURL, let b = Self.secondSampleURL else { throw SampleError.missingVideo }
+            func decode(_ url: URL) async throws -> [CGImage] {
+                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
+                generator.appliesPreferredTrackTransform = true
+                generator.maximumSize = CGSize(width: 192, height: 108)
+                generator.requestedTimeToleranceBefore = CMTime(value: 1,timescale: 24)
+                generator.requestedTimeToleranceAfter = CMTime(value: 1,timescale: 24)
+                var frames: [CGImage] = []
+                for i in 0..<24 {
+                    try Task.checkCancellation()
+                    let (image,_) = try await generator.image(at: CMTime(value: Int64(i*2),timescale:24))
+                    frames.append(image)
+                }
+                return frames
+            }
+            return (try await decode(a), try await decode(b))
+        }
+        framesTask = task
+        do { return try await task.value }
+        catch { framesTask = nil; throw error }
+    }
+
+    func preview(kind: String, animated: Bool) async throws -> VideoEffectSampleCache.Preview {
+        let key = "\(kind)|\(animated)" as NSString
+        if let hit = cache.object(forKey: key) { return hit.preview }
+        let (first,second) = try await originals()
+        try Task.checkCancellation()
+        if let hit = cache.object(forKey: key) { return hit.preview }
+        let bounds = CGRect(x: 0,y: 0,width: 192,height: 108)
+        func normalized(_ frame: CGImage) -> CIImage {
+            let source = CIImage(cgImage: frame)
+            return source.transformed(by: CGAffineTransform(scaleX: bounds.width/source.extent.width,
+                                                           y: bounds.height/source.extent.height)).cropped(to: bounds)
+        }
+        var images: [CGImage] = []
+        for i in animated ? Array(0..<24) : [11] {
+            try Task.checkCancellation()
+            let progress = min(1,max(0,(Double(i)-4)/15))
+            let result = try autoreleasepool {
+                let a = normalized(first[i]), b = normalized(second[i])
+                let rendered = TransitionRenderer.render(kind, from: a, to: b, bounds: bounds, progress: progress)
+                guard let frame = context.createCGImage(rendered, from: bounds) else { throw SampleError.missingFrame }
+                return frame
+            }
+            images.append(result)
+            await Task.yield()
+        }
+        try Task.checkCancellation()
+        let result = VideoEffectSampleCache.Preview(frames: images, interval: 1/12)
+        cache.setObject(Box(result), forKey: key, cost: images.reduce(0) { $0+$1.bytesPerRow*$1.height })
+        return result
+    }
+}
diff --git a/ios/VideoEditApp/Models/Project.swift b/ios/VideoEditApp/Models/Project.swift
index 5d39f7261f79bf52ee4a55ca898042f1cb55ed88..d8c64993ed8b67eb8fadfcf7f18d507d3362f458 100644
--- a/ios/VideoEditApp/Models/Project.swift
+++ b/ios/VideoEditApp/Models/Project.swift
@@ -144,6 +144,166 @@ struct CanvasEditDraft: Equatable {
     }
 }
 
+// 전환 ID는 프로젝트에 저장되므로 기존 10개 ID를 그대로 유지합니다.
+enum TransitionCatalog {
+    struct Entry: Identifiable, Equatable {
+        let id: String
+        let title: String
+        let detail: String
+        let category: String
+        let icon: String
+        init(_ id: String, _ title: String, _ detail: String, _ category: String, _ icon: String) {
+            self.id = id; self.title = title; self.detail = detail; self.category = category; self.icon = icon
+        }
+    }
+
+    static let entries: [Entry] = [
+        .init("dissolve","디졸브","두 화면이 부드럽게 겹쳐요","기본","circle.lefthalf.filled"),
+        .init("fade_black","페이드 블랙","검정 화면을 거쳐 전환","기본","circle.fill"),
+        .init("fade_white","페이드 화이트","흰 화면을 거쳐 전환","기본","circle"),
+        .init("fade_gray","페이드 그레이","회색 화면을 거쳐 전환","기본","circle.lefthalf.filled"),
+        .init("flash","화이트 플래시","짧고 강한 빛으로 연결","기본","bolt.fill"),
+        .init("soft_flash","소프트 플래시","부드러운 빛과 디졸브","기본","sun.max"),
+        .init("slide_left","왼쪽 슬라이드","두 장면이 왼쪽으로 이동","이동","arrow.left"),
+        .init("slide_right","오른쪽 슬라이드","두 장면이 오른쪽으로 이동","이동","arrow.right"),
+        .init("slide_up","위 슬라이드","두 장면이 위쪽으로 이동","이동","arrow.up"),
+        .init("slide_down","아래 슬라이드","두 장면이 아래쪽으로 이동","이동","arrow.down"),
+        .init("slide_diagonal","대각선 슬라이드","대각선으로 밀어서 연결","이동","arrow.up.left"),
+        .init("cover_left","왼쪽 덮기","새 화면이 오른쪽에서 덮어요","이동","arrow.left.to.line"),
+        .init("cover_right","오른쪽 덮기","새 화면이 왼쪽에서 덮어요","이동","arrow.right.to.line"),
+        .init("cover_up","위 덮기","새 화면이 아래에서 덮어요","이동","arrow.up.to.line"),
+        .init("cover_down","아래 덮기","새 화면이 위에서 덮어요","이동","arrow.down.to.line"),
+        .init("reveal_left","왼쪽 걷어내기","앞 화면이 왼쪽으로 사라져요","이동","arrow.left"),
+        .init("reveal_right","오른쪽 걷어내기","앞 화면이 오른쪽으로 사라져요","이동","arrow.right"),
+        .init("reveal_up","위 걷어내기","앞 화면이 위로 사라져요","이동","arrow.up"),
+        .init("reveal_down","아래 걷어내기","앞 화면이 아래로 사라져요","이동","arrow.down"),
+        .init("wipe","왼쪽 와이프","왼쪽에서 오른쪽으로 교체","와이프","rectangle.lefthalf.inset.filled"),
+        .init("wipe_right","오른쪽 와이프","오른쪽에서 왼쪽으로 교체","와이프","rectangle.righthalf.inset.filled"),
+        .init("wipe_up","위 와이프","아래에서 위로 교체","와이프","rectangle.topthird.inset.filled"),
+        .init("wipe_down","아래 와이프","위에서 아래로 교체","와이프","rectangle.bottomthird.inset.filled"),
+        .init("wipe_soft","소프트 와이프","부드러운 경계로 교체","와이프","drop.halffull"),
+        .init("wipe_diagonal","대각선 와이프","대각선 경계가 이동","와이프","line.diagonal"),
+        .init("split_horizontal","가로 열기","중앙에서 좌우로 열려요","와이프","rectangle.split.2x1"),
+        .init("split_vertical","세로 열기","중앙에서 상하로 열려요","와이프","rectangle.split.1x2"),
+        .init("blinds_vertical","세로 블라인드","여러 세로 조각으로 교체","와이프","rectangle.split.3x1"),
+        .init("blinds_horizontal","가로 블라인드","여러 가로 조각으로 교체","와이프","rectangle.split.1x2"),
+        .init("checker","체크보드","격자 모양으로 화면 교체","와이프","square.grid.3x3"),
+        .init("iris_open","아이리스 오픈","원이 커지면서 장면 교체","모양","circle.dotted"),
+        .init("iris_close","아이리스 클로즈","원이 닫히며 장면 교체","모양","circle.inset.filled"),
+        .init("diamond","다이아몬드","마름모가 커지며 장면 교체","모양","diamond"),
+        .init("box_open","사각형 열기","중앙 사각형이 확대돼요","모양","square.dashed"),
+        .init("zoom","줌 인","새 화면을 확대하며 연결","줌·회전","arrow.up.left.and.arrow.down.right"),
+        .init("zoom_out","줌 아웃","새 화면을 축소하며 연결","줌·회전","arrow.down.right.and.arrow.up.left"),
+        .init("zoom_cross","줌 크로스","두 화면의 크기가 교차","줌·회전","plus.magnifyingglass"),
+        .init("spin","시계 회전","시계 방향으로 돌며 전환","줌·회전","arrow.clockwise"),
+        .init("spin_reverse","반시계 회전","반대 방향으로 돌며 전환","줌·회전","arrow.counterclockwise"),
+        .init("spin_zoom","회전 줌","확대와 회전이 함께 적용","줌·회전","arrow.triangle.2.circlepath"),
+        .init("blur","블러 디졸브","흐려졌다 선명해져요","효과","drop"),
+        .init("motion_blur_x","가로 모션 블러","가로 방향 속도감","효과","wind"),
+        .init("motion_blur_y","세로 모션 블러","세로 방향 속도감","효과","wind"),
+        .init("pixel","픽셀 전환","픽셀 블록이 커졌다 작아져요","효과","square.grid.3x3"),
+        .init("glitch","글리치","색 채널과 화면이 흔들려요","효과","waveform.path"),
+        .init("shake","셰이크","짧은 흔들림으로 연결","효과","camera.metering.unknown"),
+        .init("ripple","물결","중앙부터 물결 왜곡","효과","water.waves"),
+        .init("film_burn","필름 번","따뜻한 필름 빛과 전환","효과","flame")
+    ]
+    static let categories = ["인기","전체","기본","이동","와이프","모양","줌·회전","효과","즐겨찾기"]
+    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
+    static let popular = ["dissolve","fade_black","slide_left","wipe_soft","zoom","blur","flash","iris_open","glitch","spin"]
+    static func filtered(category: String, search: String, favorites: Set<String>) -> [Entry] {
+        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
+        if !query.isEmpty {
+            return entries.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query) }
+        }
+        if category == "인기" { return popular.compactMap { byID[$0] } }
+        if category == "전체" { return entries }
+        if category == "즐겨찾기" { return entries.filter { favorites.contains($0.id) } }
+        return entries.filter { $0.category == category }
+    }
+}
+
+// 전환은 경계 전후의 영상 구간만 사용하며 프로젝트 길이와 오디오를 변경하지 않습니다.
+struct TransitionTiming: Equatable {
+    let kind: String
+    var before: Double
+    var after: Double
+    var duration: Double { before + after }
+
+    static func safe(_ value: Double, maximum: Double) -> Double {
+        guard value.isFinite, maximum.isFinite else { return 0 }
+        return max(0, min(maximum, value))
+    }
+
+    static func raw(left: EditClip, right: EditClip) -> TransitionTiming? {
+        guard left.transitionTarget == right.id, let kind = left.transitionOut, TransitionCatalog.byID[kind] != nil else { return nil }
+        let fallback = safe(left.transitionDuration ?? 0.6, maximum: min(left.duration,right.duration)) / 2
+        return TransitionTiming(kind: kind,
+            before: safe(left.transitionBefore ?? fallback, maximum: left.duration),
+            after: safe(left.transitionAfter ?? fallback, maximum: right.duration))
+    }
+
+    // 한 클립의 시작/끝 전환이 겹치면 비례 축소하여 항상 한 경계만 활성화됩니다.
+    static func resolved(_ clips: [EditClip]) -> [TransitionTiming?] {
+        guard clips.count > 1 else { return [] }
+        var result = (0..<(clips.count-1)).map { raw(left: clips[$0], right: clips[$0+1]) }
+        for index in clips.indices {
+            let incoming = index > 0 ? result[index-1]?.after ?? 0 : 0
+            let outgoing = index < result.count ? result[index]?.before ?? 0 : 0
+            let total = incoming + outgoing
+            if total > clips[index].duration, total > 0 {
+                let scale = max(0,clips[index].duration) / total
+                if index > 0 { result[index-1]?.after = incoming * scale }
+                if index < result.count { result[index]?.before = outgoing * scale }
+            }
+        }
+        return result
+    }
+}
+
+struct TransitionEditDraft: Equatable {
+    let leftID: UUID
+    let rightID: UUID
+    var kind: String?
+    var before: Double
+    var after: Double
+    var allBoundaries = false
+    private let initialKind: String?
+    private let initialBefore: Double
+    private let initialAfter: Double
+
+    init(left: EditClip, right: EditClip, existing: TransitionTiming?) {
+        leftID = left.id; rightID = right.id; kind = existing?.kind
+        before = existing?.before ?? min(0.3,left.duration)
+        after = existing?.after ?? min(0.3,right.duration)
+        initialKind = kind; initialBefore = before; initialAfter = after
+    }
+
+    func index(in clips: [EditClip]) -> Int? {
+        guard let i = clips.firstIndex(where: { $0.id == leftID }), i+1 < clips.count, clips[i+1].id == rightID else { return nil }
+        return i
+    }
+
+    func applying(to clips: [EditClip]) -> [EditClip] {
+        guard let selected = index(in: clips) else { return clips }
+        if !allBoundaries, kind == initialKind, before == initialBefore, after == initialAfter { return clips }
+        var edited = clips
+        for i in 0..<(clips.count-1) where i == selected || allBoundaries {
+            if let kind, TransitionCatalog.byID[kind] != nil {
+                let a = TransitionTiming.safe(before, maximum: clips[i].duration)
+                let b = TransitionTiming.safe(after, maximum: clips[i+1].duration)
+                if a+b > 0.001 {
+                    edited[i].transitionOut = kind; edited[i].transitionTarget = clips[i+1].id
+                    edited[i].transitionBefore = a; edited[i].transitionAfter = b; edited[i].transitionDuration = a+b
+                    continue
+                }
+            }
+            edited[i].transitionOut = nil; edited[i].transitionTarget = nil
+            edited[i].transitionBefore = nil; edited[i].transitionAfter = nil; edited[i].transitionDuration = nil
+        }
+        return edited
+    }
+}
+
 struct SubtitleCue: Equatable {
     var start: Double
     var end: Double
diff --git a/ios/VideoEditApp/TransitionSampleB.mp4 b/ios/VideoEditApp/TransitionSampleB.mp4
new file mode 100644
index 0000000000000000000000000000000000000000..0096ef98feb4b4b5f83ca61673d6f80e7e48f531
GIT binary patch
literal 20355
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
U=l#Gh1gdowbb=d#Ue*-up?bZ?O#lD@

literal 0
HcmV?d00001

diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index d53d612e986ae4e07d8287f39db593906a670ed5..ffd260ef3ede9479ecf9be21b7f5cdcd117eaa41 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -585,11 +585,6 @@ private struct TimelineAudioMedia {
     let cue: AudioCue?
 }
 
-private struct TransitionBoundary: Identifiable {
-    let id: UUID
-    let nextID: UUID
-}
-
 // 세로 정렬 드래그는 시간 이동 드래그와 별개의 상태입니다.
 private struct TrackRowDrag {
     let id: TrackKind
@@ -1087,6 +1082,76 @@ private struct AudioSpeedSettings: View {
 }
 
 // 화면에서 실제로 보이는 셀만 샘플 렌더링 및 반복 재생을 요청합니다.
+private struct TransitionSampleThumbnail: View {
+    static let viewport = "transitionSampleViewport"
+    let entry: TransitionCatalog.Entry
+    let viewportHeight: CGFloat
+    let autoplay: Bool
+    @Environment(\.accessibilityReduceMotion) private var reduceMotion
+    @State private var visible = false
+    @State private var poster: CGImage?
+    @State private var loop: VideoEffectSampleCache.Preview?
+    @State private var failed = false
+
+    private var mode: Int { visible ? (autoplay && !reduceMotion ? 2 : 1) : 0 }
+    var body: some View {
+        ZStack {
+            AppTheme.surface
+            if mode == 2, let loop {
+                TimelineView(.animation(minimumInterval: loop.interval, paused: !visible)) { tick in
+                    if let frame = loop.frame(at: tick.date) { sample(frame) }
+                }
+            } else if let poster { sample(poster) }
+            else {
+                VStack(spacing: 4) {
+                    Image(systemName: entry.icon).font(.system(size: 20, weight: .medium))
+                    Text(failed ? "샘플 없음" : "준비 중").font(.system(size: 9))
+                }.foregroundStyle(AppTheme.secondaryText)
+            }
+        }.frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 8))
+            .overlay(alignment: .bottomTrailing) {
+                Image(systemName: mode == 2 && loop != nil ? "repeat" : "play.fill")
+                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
+                    .padding(5).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5)).padding(3)
+            }
+            .background {
+                GeometryReader { geo in
+                    let frame = geo.frame(in: .named(Self.viewport))
+                    Color.clear.onAppear { update(frame) }
+                        .onChange(of: frame) { _, rect in update(rect) }
+                        .onChange(of: viewportHeight) { _, _ in update(frame) }
+                }
+            }
+            .task(id: mode) {
+                let request = mode
+                guard request > 0 else { return }
+                failed = false
+                do {
+                    let still = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: false)
+                    try Task.checkCancellation()
+                    poster = still.frames.first
+                    if request == 2 {
+                        let frames = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: true)
+                        try Task.checkCancellation(); loop = frames
+                    }
+                } catch { if !Task.isCancelled { failed = true } }
+            }
+            .onChange(of: mode) { _, request in if request != 2 { loop = nil } }
+            .onDisappear { visible = false; poster = nil; loop = nil }
+            .accessibilityHidden(true)
+    }
+
+    private func update(_ frame: CGRect) {
+        let overlap = min(frame.maxY,viewportHeight) - max(frame.minY,0)
+        visible = viewportHeight > 0 && overlap > 8
+        if !visible { poster = nil; loop = nil }
+    }
+    private func sample(_ frame: CGImage) -> some View {
+        Image(decorative: frame, scale: 1, orientation: .up).resizable().scaledToFill()
+            .frame(width: 112,height: 63).clipped()
+    }
+}
+
 private struct EffectSampleThumbnail: View {
     static let viewport = "videoEffectSampleViewport"
     let entry: VideoEffectCatalog.Entry
@@ -1375,7 +1440,20 @@ struct EditorView: View {
     @State private var subtitleDocument = SubtitleDocument(text: "")
     @Environment(\.scenePhase) private var scenePhase
     @State private var playhead: Double = 0
-    @State private var transitionBoundary: TransitionBoundary?
+    @State private var transitionDraft: TransitionEditDraft?
+    @State private var transitionTab = "전환"
+    @State private var transitionCategory = "인기"
+    @State private var transitionSearchVisible = false
+    @State private var transitionSearch = ""
+    @FocusState private var transitionSearchFocused: Bool
+    @State private var transitionReturnPosition: (time: Double, offset: Double)?
+    @State private var transitionRefreshTask: Task<Void, Never>?
+    @State private var transitionPlaybackRange: ClosedRange<Double>?
+    @AppStorage("transitionFavorites") private var transitionFavoriteIDs = ""
+    @AppStorage("transitionSampleAutoplay") private var transitionSampleAutoplay = true
+    @AppStorage("transitionPortraitFraction") private var transitionPortraitFraction = 0.65
+    @AppStorage("transitionLandscapeFraction") private var transitionLandscapeFraction = 0.65
+    @GestureState private var transitionResizeTranslation: CGFloat = 0
     @State private var selectedClipID: UUID?
     @State private var previewTask: Task<Void, Never>?
     @State private var previewLoading = false
@@ -1602,6 +1680,11 @@ struct EditorView: View {
             guard let item = notification.object as? AVPlayerItem, item === player.currentItem,
                   wantsPlayback, !isSeeking, !previewLoading,
                   player.currentTime().seconds >= project.duration - 0.08 else { return }
+            if let range = transitionPlaybackRange {
+                playhead = range.lowerBound
+                seekPreview(playAfter: true)
+                return
+            }
             pausePlayback()
             playhead = project.duration
             schedulePreviewStill(item: item, logicalTime: playhead)
@@ -1649,6 +1732,7 @@ struct EditorView: View {
             // 전체화면 미리보기 전환 중에는 플레이어를 유지합니다.
             guard !showFullPreview else { return }
             effectRefreshTask?.cancel()
+            transitionRefreshTask?.cancel(); transitionRefreshTask = nil
             if canvasMode { discardCanvasDraft() }
             cancelColorFastPreview(); colorSourceTask?.cancel(); colorReferenceTask?.cancel()
             cancelPreviewStill(clear: true)
@@ -1832,7 +1916,6 @@ struct EditorView: View {
         .fileImporter(isPresented: $showMusicPicker,
                       allowedContentTypes: audioImportContentTypes,
                       onCompletion: handleAudioImport)
-        .sheet(item: $transitionBoundary) { boundary in transitionPicker(boundary) }
         .sheet(isPresented: $showSubtitleTranslation) {
             if #available(iOS 18.0, *) {
                 SubtitleTranslationView(items: project.canvasOverlays.filter { $0.hidden != true && $0.locked != true && !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { original, translated, keepOriginal in
@@ -1867,7 +1950,9 @@ struct EditorView: View {
     private var editorScreen: some View {
         GeometryReader { geometry in
             Group {
-                if canvasMode {
+                if transitionDraft != nil {
+                    AnyView(transitionEditorLayout(size: geometry.size))
+                } else if canvasMode {
                     AnyView(canvasEditorLayout(size: geometry.size))
                 } else if stickerMode {
                     stickerEditorLayout(size: geometry.size)
@@ -2207,7 +2292,7 @@ struct EditorView: View {
                 }.frame(width: width, height: height)
                     .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
             }
-        }.allowsHitTesting(!showFullPreview && trimDragClipID == nil && !audioMode && !canvasMode && effectDraft == nil && colorDraft == nil &&
+        }.allowsHitTesting(!showFullPreview && trimDragClipID == nil && !audioMode && transitionDraft == nil && !canvasMode && effectDraft == nil && colorDraft == nil &&
                            !(activeTool == "오디오" && selectedAudioCue != nil && audioTimelineTool != nil))
         .onChange(of: overlayMoveGestureActive) { _, active in
             guard !active else { return }
@@ -2575,9 +2660,9 @@ struct EditorView: View {
                                 let boundary = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
                                 let target = project.clips[index + 1]
                                 Button {
-                                    pausePlayback(); transitionBoundary = TransitionBoundary(id: clip.id, nextID: target.id)
+                                    beginTransitionEditor(leftID: clip.id, rightID: target.id)
                                 } label: {
-                                    Image(systemName: "arrow.left.arrow.right")
+                                    Image(systemName: clip.transitionTarget == target.id ? (TransitionCatalog.byID[clip.transitionOut ?? ""]?.icon ?? "arrow.left.arrow.right") : "arrow.left.arrow.right")
                                         .font(.system(size: 11, weight: .bold))
                                         .foregroundStyle(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accentForeground : AppTheme.primaryText).frame(width: 32, height: 32)
                                         .background(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accent : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
@@ -3728,73 +3813,482 @@ struct EditorView: View {
             }
     }
 
-    private func transitionPicker(_ boundary: TransitionBoundary) -> some View {
-        NavigationStack {
-            ScrollView {
-            VStack(alignment: .leading, spacing: 16) {
-                Text("화면 전환").font(.title2.bold())
-                if let index = project.clips.firstIndex(where: { $0.id == boundary.id }), index + 1 < project.clips.count, project.clips[index + 1].id == boundary.nextID {
-                    Text("클립 \(index + 1) → 클립 \(index + 2)").font(.subheadline).foregroundStyle(AppTheme.secondaryText)
-                    let clip = project.clips[index]
-                    let next = project.clips[index + 1]
-                    let selected = clip.transitionTarget == next.id ? clip.transitionOut : nil
-                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
-                        ForEach(["없음", "페이드 블랙", "페이드 화이트", "왼쪽 슬라이드", "오른쪽 슬라이드", "위 슬라이드", "아래 슬라이드", "줌", "블러", "회전", "와이프"], id: \.self) { title in
-                            let value = ["페이드 블랙":"fade_black", "페이드 화이트":"fade_white", "왼쪽 슬라이드":"slide_left", "오른쪽 슬라이드":"slide_right", "위 슬라이드":"slide_up", "아래 슬라이드":"slide_down", "줌":"zoom", "블러":"blur", "회전":"spin", "와이프":"wipe"][title]
-                            Button {
-                                pushUndo(); project.clips[index].transitionOut = value
-                                project.clips[index].transitionTarget = value == nil ? nil : next.id
-                                project.clips[index].transitionDuration = value == nil ? nil : (clip.transitionDuration ?? 0.6)
-                                if value == nil {
-                                    project.clips[index].transitionBefore = nil
-                                    project.clips[index].transitionAfter = nil
-                                }
-                                persist(); refreshPreview()
-                            } label: {
-                                VStack(spacing: 8) {
-                                    Image(systemName: ["없음":"circle.slash", "페이드 블랙":"circle.lefthalf.filled", "페이드 화이트":"circle.righthalf.filled", "왼쪽 슬라이드":"arrow.left", "오른쪽 슬라이드":"arrow.right", "위 슬라이드":"arrow.up", "아래 슬라이드":"arrow.down", "줌":"arrow.up.left.and.arrow.down.right", "블러":"drop.halffull", "회전":"arrow.triangle.2.circlepath", "와이프":"rectangle.lefthalf.inset.filled"][title] ?? "circle").font(.title2)
-                                    Text(title).font(.caption)
-                                }.frame(maxWidth: .infinity, minHeight: 76)
-                                    .background(selected == value ? AppTheme.accent.opacity(0.25) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
-                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == value ? AppTheme.accent : .clear, lineWidth: 2))
+    // MARK: - 화면 전환 스튜디오
+
+    private var transitionIndex: Int? { transitionDraft?.index(in: project.clips) }
+    private var transitionSelectedTiming: TransitionTiming? {
+        guard let draft = transitionDraft, let index = transitionIndex else { return nil }
+        return TransitionTiming.resolved(draft.applying(to: project.clips))[index]
+    }
+    private var transitionCut: Double {
+        guard let index = transitionIndex else { return 0 }
+        return project.clips.prefix(index+1).reduce(0) { $0+$1.duration }
+    }
+    private var transitionLimits: (before: Double, after: Double) {
+        guard let index = transitionIndex else { return (0,0) }
+        let left = project.clips[index], right = project.clips[index+1]
+        if transitionDraft?.allBoundaries == true { return (left.duration,right.duration) }
+        let timings = TransitionTiming.resolved(project.clips)
+        let previous = index > 0 ? timings[index-1]?.after ?? 0 : 0
+        let next = index+1 < timings.count ? timings[index+1]?.before ?? 0 : 0
+        return (max(0,left.duration-previous),max(0,right.duration-next))
+    }
+    private var transitionReplayRange: ClosedRange<Double> {
+        guard let index = transitionIndex else { return 0...max(0.001,project.duration) }
+        let cut = transitionCut
+        let timing = transitionSelectedTiming
+        let lower = max(cut-project.clips[index].duration, cut-(timing?.before ?? 0)-0.35)
+        let upper = min(cut+project.clips[index+1].duration, cut+(timing?.after ?? 0)+0.35)
+        return lower...max(lower+0.001, upper)
+    }
+
+    private func beginTransitionEditor(leftID: UUID, rightID: UUID) {
+        guard transitionDraft == nil, !canvasMode, !overlayDraftMode, !audioMode, !audioBusy,
+              effectDraft == nil, colorDraft == nil, !importing,
+              let index = project.clips.firstIndex(where: { $0.id == leftID }),
+              index+1 < project.clips.count, project.clips[index+1].id == rightID else { return }
+        pausePlayback()
+        transitionReturnPosition = (playhead,timelineViewportOffset)
+        let existing = TransitionTiming.resolved(project.clips)[index]
+        transitionDraft = TransitionEditDraft(left: project.clips[index], right: project.clips[index+1], existing: existing)
+        transitionTab = "전환"; transitionCategory = existing.flatMap { TransitionCatalog.byID[$0.kind]?.category } ?? "인기"
+        resetTransitionSearch()
+        showTransitionFrame()
+        refreshPreview()
+    }
+
+    private func finishTransitionEditor(save: Bool) {
+        guard let draft = transitionDraft else { return }
+        if save {
+            guard draft.index(in: project.clips) != nil else { return }
+            let updated = draft.applying(to: project.clips)
+            if updated != project.clips { pushUndo(); project.clips = updated; persist() }
+        }
+        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
+        pausePlayback(); transitionDraft = nil; resetTransitionSearch()
+        if let position = transitionReturnPosition {
+            playhead = min(project.duration,max(0,position.time)); timelineViewportOffset = position.offset
+        }
+        transitionReturnPosition = nil
+        refreshPreview()
+    }
+
+    private func showTransitionFrame() {
+        let timing = transitionSelectedTiming
+        let cut = transitionCut
+        // 검정/흰색 페이드의 정확한 중앙만 멈춰 보이지 않도록 전환이 진행 중인 시점으로 이동합니다.
+        if let timing, timing.before > 0.001 { playhead = max(0,cut-timing.before*0.45) }
+        else if let timing, timing.after > 0.001 { playhead = min(project.duration,cut+timing.after*0.45) }
+        else { playhead = min(project.duration,max(0,cut-0.04)) }
+    }
+
+    private func scheduleTransitionPreview(immediate: Bool = false) {
+        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
+        pausePlayback()
+        showTransitionFrame()
+        if immediate { refreshPreview(); return }
+        transitionRefreshTask = Task { @MainActor in
+            try? await Task.sleep(for: .milliseconds(180))
+            guard !Task.isCancelled, transitionDraft != nil else { return }
+            transitionRefreshTask = nil
+            refreshPreview()
+        }
+    }
+
+    private func chooseTransition(_ kind: String?) {
+        guard var draft = transitionDraft else { return }
+        transitionSearchFocused = false
+        draft.kind = kind
+        if kind != nil {
+            let limits = transitionLimits
+            draft.before = min(limits.before, max(0,draft.before))
+            draft.after = min(limits.after, max(0,draft.after))
+            if draft.before+draft.after <= 0.001 {
+                draft.before = min(0.3,limits.before); draft.after = min(0.3,limits.after)
+            }
+        }
+        transitionDraft = draft; scheduleTransitionPreview(immediate: true)
+        UISelectionFeedbackGenerator().selectionChanged()
+    }
+
+    private func setTransitionTime(before: Double? = nil, after: Double? = nil, immediate: Bool = false) {
+        guard var draft = transitionDraft, draft.kind != nil else { return }
+        let limits = transitionLimits
+        if let before { draft.before = TransitionTiming.safe(before, maximum: limits.before) }
+        if let after { draft.after = TransitionTiming.safe(after, maximum: limits.after) }
+        transitionDraft = draft; scheduleTransitionPreview(immediate: immediate)
+    }
+
+    private func setTransitionTotal(_ seconds: Double, immediate: Bool = false) {
+        let limits = transitionLimits
+        let target = min(limits.before+limits.after,max(0,seconds))
+        var before = min(limits.before,target/2), after = min(limits.after,target/2)
+        before += min(limits.before-before,max(0,target-before-after))
+        after += min(limits.after-after,max(0,target-before-after))
+        setTransitionTime(before: before, after: after, immediate: immediate)
+    }
+
+    private func toggleTransitionScope() {
+        guard var draft = transitionDraft else { return }
+        draft.allBoundaries.toggle(); transitionDraft = draft
+        let limits = transitionLimits
+        draft.before = min(limits.before,draft.before); draft.after = min(limits.after,draft.after)
+        transitionDraft = draft; scheduleTransitionPreview(immediate: true)
+    }
+
+    private func playTransitionPreview() {
+        if wantsPlayback { pausePlayback(); return }
+        guard transitionDraft != nil, !previewLoading, previewError == nil, transitionRefreshTask == nil,
+              player.currentItem != nil else { return }
+        let range = transitionReplayRange
+        playhead = range.lowerBound
+        transitionPlaybackRange = range
+        wantsPlayback = true
+        seekPreview(playAfter: true)
+    }
+
+    private func transitionPanelFraction(landscape: Bool, available: CGFloat) -> CGFloat {
+        let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
+        return StickerPanelLayout.fraction(stored.isFinite ? stored : 0.65, available: available,
+                                          landscape: landscape, translation: transitionResizeTranslation)
+    }
+    private func saveTransitionFraction(_ fraction: CGFloat, landscape: Bool) {
+        if landscape { transitionLandscapeFraction = Double(fraction) }
+        else { transitionPortraitFraction = Double(fraction) }
+    }
+    private func transitionResizeHandle(landscape: Bool, available: CGFloat) -> some View {
+        Capsule().fill(AppTheme.secondaryText.opacity(0.8))
+            .frame(width: landscape ? 4 : 36,height: landscape ? 36 : 4)
+            .frame(maxWidth: landscape ? 24 : .infinity,maxHeight: landscape ? .infinity : 24)
+            .background(AppTheme.surface).contentShape(Rectangle())
+            .gesture(DragGesture(minimumDistance: 3,coordinateSpace: .global)
+                .updating($transitionResizeTranslation) { value,state,transaction in
+                    transaction.animation = nil
+                    state = landscape ? value.translation.width : value.translation.height
+                }.onEnded { value in
+                    let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
+                    let movement = landscape ? value.translation.width : value.translation.height
+                    saveTransitionFraction(StickerPanelLayout.fraction(stored, available: available,
+                                                landscape: landscape, translation: movement), landscape: landscape)
+                })
+            .onTapGesture(count: 2) { saveTransitionFraction(0.65,landscape: landscape) }
+            .accessibilityLabel("화면 전환 편집 패널 크기")
+            .accessibilityHint("드래그하여 조절, 두 번 탭하여 기본 크기로 복원")
+            .accessibilityAdjustableAction { direction in
+                let movement: CGFloat
+                switch direction {
+                case .increment: movement = -available * 0.05
+                case .decrement: movement = available * 0.05
+                @unknown default: return
+                }
+                let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
+                saveTransitionFraction(StickerPanelLayout.fraction(stored,available: available,
+                    landscape: landscape,translation: movement), landscape: landscape)
+            }
+    }
+
+    @ViewBuilder
+    private func transitionEditorLayout(size: CGSize) -> some View {
+        let landscape = size.width > size.height
+        let available = max(1,(landscape ? size.width : size.height)-24)
+        let panel = available * transitionPanelFraction(landscape: landscape,available: available)
+        if landscape {
+            HStack(spacing: 0) {
+                AnyView(transitionVideoPreview).frame(width: available-panel).frame(maxHeight: .infinity)
+                transitionResizeHandle(landscape: true,available: available).frame(width: 24)
+                AnyView(transitionEditorPanel).frame(width: panel).frame(maxHeight: .infinity)
+            }
+        } else {
+            VStack(spacing: 0) {
+                AnyView(transitionVideoPreview).frame(height: available-panel).frame(maxWidth: .infinity)
+                transitionResizeHandle(landscape: false,available: available).frame(height: 24)
+                AnyView(transitionEditorPanel).frame(height: panel).frame(maxWidth: .infinity)
+            }
+        }
+    }
+
+    private var transitionVideoPreview: some View {
+        VStack(spacing: 0) {
+            AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
+            transitionTransport
+        }
+    }
+
+    private var transitionTransport: some View {
+        let range = transitionReplayRange
+        return VStack(spacing: 1) {
+            HStack(spacing: 6) {
+                Text(playhead.timeLabel).font(.system(size: 11,weight: .bold,design: .monospaced))
+                Spacer(minLength: 2)
+                Button { playTransitionPreview() } label: {
+                    Label(wantsPlayback ? "일시정지" : "전환 재생",systemImage: wantsPlayback ? "pause.fill" : "play.fill")
+                        .font(.system(size: 12,weight: .bold)).padding(.horizontal,10).frame(height: 32)
+                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent,in: RoundedRectangle(cornerRadius: 8))
+                }.buttonStyle(.plain).disabled(previewLoading || previewError != nil || transitionRefreshTask != nil)
+                Spacer(minLength: 2)
+                Image(systemName: "repeat").font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
+            }
+            Slider(value: Binding(get: { min(range.upperBound,max(range.lowerBound,playhead)) },
+                                  set: { seek(to: $0) }), in: range)
+                .tint(AppTheme.accent).frame(height: 20).accessibilityLabel("전환 미리보기 재생 위치")
+        }.padding(.horizontal,10).padding(.vertical,4).background(AppTheme.surface)
+    }
+
+    private var transitionEditorPanel: some View {
+        VStack(spacing: 0) {
+            transitionHeader
+            HStack(spacing: 5) {
+                fxTabButton("전환",icon: "arrow.left.arrow.right",active: transitionTab == "전환") {
+                    transitionTab = "전환"
+                }
+                fxTabButton("길이",icon: "clock",active: transitionTab == "길이") {
+                    resetTransitionSearch(); transitionTab = "길이"
+                }
+            }.padding(.horizontal,8).padding(.vertical,3)
+            if transitionTab == "전환" { transitionBrowser }
+            else {
+                ScrollView { transitionDurationContent.padding(10) }.frame(maxHeight: .infinity)
+            }
+            Divider()
+            transitionFooter
+        }.frame(maxWidth: .infinity,maxHeight: .infinity).background(AppTheme.background)
+    }
+
+    private var transitionHeader: some View {
+        HStack(spacing: 6) {
+            Button { finishTransitionEditor(save: false) } label: {
+                Image(systemName: "xmark").font(.system(size: 14,weight: .semibold))
+                    .frame(width:44,height:44).contentShape(Rectangle())
+            }.accessibilityLabel("화면 전환 취소")
+            VStack(alignment: .leading,spacing: 2) {
+                Text("화면 전환").font(.system(size: 15,weight: .bold))
+                if let index = transitionIndex {
+                    Text("클립 \(index+1) → \(index+2)").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
+                }
+            }
+            Spacer(minLength: 0)
+            Button { finishTransitionEditor(save: true) } label: {
+                Label("완료",systemImage: "checkmark").font(.system(size:12,weight:.bold))
+                    .foregroundStyle(AppTheme.accentForeground).padding(.horizontal,12).frame(height:32)
+                    .background(AppTheme.accent,in: RoundedRectangle(cornerRadius: 9)).frame(minHeight:44)
+            }.accessibilityLabel("화면 전환 적용 완료")
+        }.buttonStyle(.plain).padding(.horizontal,8).background(AppTheme.surface)
+    }
+
+    private var transitionFavorites: Set<String> { Set(transitionFavoriteIDs.split(separator: ",").map(String.init)) }
+    private func toggleTransitionFavorite(_ id: String) {
+        var favorites = transitionFavorites
+        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
+        transitionFavoriteIDs = favorites.sorted().joined(separator: ",")
+    }
+    private func resetTransitionSearch() {
+        transitionSearchFocused = false; transitionSearchVisible = false; transitionSearch = ""
+    }
+
+    private var transitionCategoryBar: some View {
+        HStack(spacing: 5) {
+            if transitionSearchVisible {
+                HStack(spacing: 6) {
+                    Image(systemName: "magnifyingglass")
+                    TextField("\(TransitionCatalog.entries.count)개 전환 검색",text: $transitionSearch)
+                        .font(.system(size:12)).focused($transitionSearchFocused).submitLabel(.search)
+                        .onSubmit { transitionSearchFocused = false }
+                    if !transitionSearch.isEmpty {
+                        Button { transitionSearch = "" } label: { Image(systemName:"xmark.circle.fill") }
+                            .buttonStyle(.plain).accessibilityLabel("검색어 지우기")
+                    }
+                }.padding(.horizontal,8).frame(height:34)
+                    .foregroundStyle(AppTheme.secondaryText).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
+                Button("닫기") { resetTransitionSearch() }
+                    .font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent).buttonStyle(.plain)
+            } else {
+                ScrollView(.horizontal,showsIndicators: false) {
+                    HStack(spacing: 5) {
+                        ForEach(TransitionCatalog.categories,id: \.self) { category in
+                            Button { transitionCategory = category } label: {
+                                Text(category).font(.system(size:12,weight:.medium)).padding(.horizontal,10).frame(height:30)
+                                    .foregroundStyle(transitionCategory == category ? AppTheme.accentForeground : AppTheme.secondaryText)
+                                    .background(transitionCategory == category ? AppTheme.accent : AppTheme.elevated,in: Capsule())
+                                    .frame(minHeight:36)
                             }.buttonStyle(.plain)
                         }
                     }
-                    if selected != nil {
-                        let boundaryTime = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
-                        let before = min(clip.duration, max(0, clip.transitionBefore ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
-                        let after = min(next.duration, max(0, clip.transitionAfter ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
-                        VStack(alignment: .leading, spacing: 12) {
-                            Text("전환 범위").font(.headline)
-                            HStack {
-                                Text("시작 \((boundaryTime - before).timeLabel)")
-                                Spacer()
-                                Text("경계 \(boundaryTime.timeLabel)")
-                                Spacer()
-                                Text("끝 \((boundaryTime + after).timeLabel)")
-                            }.font(.caption).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
-                            HStack { Text("앞 클립 시작점"); Spacer(); Text(String(format: "경계 %.1f초 전", before)) }
-                            Slider(value: Binding(get: {
-                                min(project.clips[index].duration, max(0, project.clips[index].transitionBefore ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
-                            }, set: { project.clips[index].transitionBefore = $0 }), in: 0...max(0.001, clip.duration), onEditingChanged: { editing in
-                                if editing { pushUndo() } else { persist(); refreshPreview() }
-                            }).tint(AppTheme.accent)
-                            HStack { Text("뒤 클립 끝점"); Spacer(); Text(String(format: "경계 %.1f초 후", after)) }
-                            Slider(value: Binding(get: {
-                                min(project.clips[index + 1].duration, max(0, project.clips[index].transitionAfter ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
-                            }, set: { project.clips[index].transitionAfter = $0 }), in: 0...max(0.001, next.duration), onEditingChanged: { editing in
-                                if editing { pushUndo() } else { persist(); refreshPreview() }
-                            }).tint(AppTheme.accent)
-                            Text("슬라이더로 각 클립에 적용되는 시작점과 끝점을 조절하세요.")
-                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
+                }
+                Button {
+                    transitionSearchVisible = true; transitionSearchFocused = true
+                } label: {
+                    Image(systemName:"magnifyingglass").font(.system(size:15,weight:.semibold))
+                        .frame(width:36,height:34).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
+                }.buttonStyle(.plain).accessibilityLabel("전환 검색")
+            }
+            Button { transitionSampleAutoplay.toggle() } label: {
+                Image(systemName: transitionSampleAutoplay ? "play.rectangle.fill" : "pause.rectangle")
+                    .font(.system(size:15)).foregroundStyle(transitionSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
+                    .frame(width:32,height:34)
+            }.buttonStyle(.plain).accessibilityLabel("샘플 자동 재생")
+        }.padding(.horizontal,8)
+    }
+
+    private var transitionBrowser: some View {
+        let entries = TransitionCatalog.filtered(category: transitionCategory, search: transitionSearch, favorites: transitionFavorites)
+        return VStack(spacing: 2) {
+            transitionCategoryBar
+            GeometryReader { geo in
+                ScrollView {
+                    LazyVStack(spacing: 5) {
+                        if transitionSearch.isEmpty {
+                            Button { chooseTransition(nil) } label: {
+                                HStack(spacing: 8) {
+                                    Image(systemName: "circle.slash").font(.system(size: 19)).frame(width:42,height:40)
+                                    Text("전환 없음").font(.system(size:13,weight:.semibold))
+                                    Spacer()
+                                    if transitionDraft?.kind == nil { Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
+                                }.padding(.horizontal,8).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:9))
+                            }.buttonStyle(.plain)
+                        }
+                        ForEach(entries) { entry in transitionRow(entry,viewportHeight: geo.size.height) }
+                        if entries.isEmpty {
+                            Text("전환이 없어요. 다른 카테고리나 검색어를 선택하세요.")
+                                .font(.system(size:12)).foregroundStyle(AppTheme.secondaryText).padding(20)
+                        }
+                    }.padding(.horizontal,8).padding(.vertical,5)
+                }.coordinateSpace(name:TransitionSampleThumbnail.viewport).scrollDismissesKeyboard(.interactively)
+            }
+        }.frame(maxHeight:.infinity)
+    }
+
+    private func transitionRow(_ entry: TransitionCatalog.Entry, viewportHeight: CGFloat) -> some View {
+        let selected = transitionDraft?.kind == entry.id
+        return HStack(spacing: 6) {
+            Button { chooseTransition(entry.id) } label: {
+                HStack(spacing: 9) {
+                    TransitionSampleThumbnail(entry:entry,viewportHeight:viewportHeight,
+                        autoplay:transitionSampleAutoplay && !wantsPlayback && !previewLoading)
+                    VStack(alignment:.leading,spacing:4) {
+                        Text(entry.title).font(.system(size:13,weight:selected ? .bold : .semibold)).lineLimit(1)
+                            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
+                        Text(entry.detail).font(.system(size:10)).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
+                    }
+                    Spacer(minLength:0)
+                    if selected { Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
+                }.contentShape(Rectangle())
+            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
+            Button { toggleTransitionFavorite(entry.id) } label: {
+                Image(systemName:transitionFavorites.contains(entry.id) ? "heart.fill" : "heart")
+                    .foregroundStyle(transitionFavorites.contains(entry.id) ? .pink : AppTheme.secondaryText)
+                    .font(.system(size:14,weight:.semibold)).frame(width:34,height:40)
+            }.buttonStyle(.plain).accessibilityLabel("전환 즐겨찾기")
+        }.padding(5).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:10))
+            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(selected ? AppTheme.accent : AppTheme.line,lineWidth:selected ? 2 : 1) }
+    }
+
+    private var transitionDurationContent: some View {
+        VStack(alignment:.leading,spacing:9) {
+            if let draft = transitionDraft, draft.kind != nil {
+                let timing = transitionSelectedTiming
+                let before = timing?.before ?? 0, after = timing?.after ?? 0
+                let limits = transitionLimits
+                HStack {
+                    Text("전환 길이").font(.system(size:13,weight:.bold))
+                    Spacer()
+                    Text(String(format:"%.2f초",before+after)).font(.system(size:13,weight:.bold,design:.monospaced)).foregroundStyle(AppTheme.accent)
+                }
+                transitionRangeDiagram(before:before,after:after)
+                ScrollView(.horizontal,showsIndicators:false) {
+                    HStack(spacing:5) {
+                        ForEach([0.2,0.5,1.0,1.5,2.0,3.0],id:\.self) { seconds in
+                            Button { setTransitionTotal(seconds,immediate:true) } label: {
+                                Text(String(format:"%.1f초",seconds)).font(.system(size:12,weight:.medium))
+                                    .padding(.horizontal,9).frame(height:32)
+                                    .foregroundStyle(abs(before+after-seconds)<0.04 ? AppTheme.accentForeground : AppTheme.secondaryText)
+                                    .background(abs(before+after-seconds)<0.04 ? AppTheme.accent : AppTheme.elevated,in:Capsule())
+                            }.buttonStyle(.plain)
                         }
                     }
-                } else {
-                    Text("클립 순서가 변경되어 이 전환을 편집할 수 없습니다.").foregroundStyle(AppTheme.secondaryText)
                 }
-            }.padding(20)
-            }.background(AppTheme.background).toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { transitionBoundary = nil } } }
-        }.presentationDetents([.medium, .large])
+                Slider(value:Binding(get:{ min(limits.before+limits.after,max(0, (transitionDraft?.before ?? 0)+(transitionDraft?.after ?? 0))) },
+                    set:{ setTransitionTotal($0) }),in:0...max(0.001,limits.before+limits.after),
+                    onEditingChanged:{ if !$0 { scheduleTransitionPreview(immediate:true) } })
+                    .tint(AppTheme.accent).accessibilityLabel("전체 전환 길이")
+                Divider()
+                Text("경계 앞·뒤 미세 조정").font(.system(size:13,weight:.semibold))
+                transitionSideSlider("앞 클립",value:before,limit:limits.before,isBefore:true)
+                transitionSideSlider("뒤 클립",value:after,limit:limits.after,isBefore:false)
+                if abs(before-draft.before)>0.001 || abs(after-draft.after)>0.001 {
+                    Text("인접 전환과 겹치지 않도록 실제 적용 길이를 자동으로 조절했어요.")
+                        .font(.system(size:11)).foregroundStyle(AppTheme.accent)
+                }
+                Text("영상 길이와 오디오 위치는 그대로 유지됩니다. 상대 클립은 잘라낸 영상이 노출되지 않도록 경계 프레임을 사용합니다.")
+                    .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
+            } else {
+                VStack(spacing:8) {
+                    Image(systemName:"clock").font(.system(size:26)).foregroundStyle(AppTheme.secondaryText)
+                    Text("먼저 전환을 선택하세요.").font(.system(size:13,weight:.semibold))
+                    Button("전환 선택") { transitionTab = "전환" }.font(.system(size:12)).buttonStyle(.bordered).tint(AppTheme.accent)
+                }.frame(maxWidth:.infinity).padding(20)
+            }
+        }
+    }
+
+    private func transitionSideSlider(_ title: String, value: Double, limit: Double, isBefore: Bool) -> some View {
+        VStack(spacing:2) {
+            HStack {
+                Text(title).font(.system(size:12,weight:.medium)); Spacer()
+                Text(String(format:"%.2f초",value)).font(.system(size:12,design:.monospaced)).foregroundStyle(AppTheme.accent)
+            }
+            Slider(value:Binding(get:{ min(limit,max(0,isBefore ? (transitionDraft?.before ?? 0) : (transitionDraft?.after ?? 0))) },
+                set:{ if isBefore { setTransitionTime(before:$0) } else { setTransitionTime(after:$0) } }),
+                in:0...max(0.001,limit),onEditingChanged:{ if !$0 { scheduleTransitionPreview(immediate:true) } })
+                .tint(AppTheme.accent).disabled(limit<=0.001).accessibilityLabel(title+" 전환 길이")
+        }
+    }
+
+    private func transitionRangeDiagram(before: Double, after: Double) -> some View {
+        let total = max(0.001,before+after)
+        return VStack(spacing:5) {
+            HStack {
+                Text((transitionCut-before).timeLabel)
+                Spacer()
+                Text("경계 "+transitionCut.timeLabel)
+                Spacer()
+                Text((transitionCut+after).timeLabel)
+            }.font(.system(size:10,design:.monospaced)).foregroundStyle(AppTheme.secondaryText)
+            GeometryReader { geo in
+                let split = geo.size.width * CGFloat(before/total)
+                ZStack(alignment:.leading) {
+                    HStack(spacing:0) {
+                        Rectangle().fill(AppTheme.video.opacity(0.65)).frame(width:split)
+                        Rectangle().fill(AppTheme.accent.opacity(0.65))
+                    }
+                    Rectangle().fill(.white).frame(width:2).position(x:split,y:geo.size.height/2)
+                }.clipShape(RoundedRectangle(cornerRadius:7))
+                    .overlay {
+                        HStack { Text("앞 클립"); Spacer(); Text("뒤 클립") }
+                            .font(.system(size:10,weight:.semibold)).foregroundStyle(.white).padding(.horizontal,8)
+                    }
+            }.frame(height:32)
+        }
+    }
+
+    private var transitionFooter: some View {
+        HStack(spacing:8) {
+            Button {
+                resetTransitionSearch(); transitionTab = "길이"
+            } label: {
+                Label(transitionSelectedTiming.map { String(format:"%.2f초",$0.duration) } ?? "전환 없음",
+                      systemImage:"clock").font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent)
+            }.buttonStyle(.plain)
+            Spacer(minLength:0)
+            Button { toggleTransitionScope() } label: {
+                Label(transitionDraft?.allBoundaries == true ? "모든 경계" : "현재 경계",
+                      systemImage:transitionDraft?.allBoundaries == true ? "checkmark.circle.fill" : "square.stack")
+                    .font(.system(size:11,weight:.semibold))
+                    .foregroundStyle(transitionDraft?.allBoundaries == true ? AppTheme.accent : AppTheme.secondaryText)
+                    .padding(.horizontal,8).frame(height:34)
+                    .background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
+            }.buttonStyle(.plain).accessibilityLabel("모든 클립 경계에 적용")
+                .accessibilityAddTraits(transitionDraft?.allBoundaries == true ? .isSelected : [])
+        }.padding(.horizontal,10).frame(minHeight:44).background(AppTheme.surface)
     }
 
     // MARK: - 영상 효과 스튜디오
@@ -9288,6 +9782,7 @@ struct EditorView: View {
         pushUndo(); let clip = project.clips.remove(at: index); project.clips.insert(clip, at: destination); persist(); refreshPreview()
     }
     private func pausePlayback() {
+        transitionPlaybackRange = nil
         wantsPlayback = false
         player.pause()
     }
@@ -9351,6 +9846,7 @@ struct EditorView: View {
     }
 
     private func togglePlayback() {
+        if transitionDraft != nil { playTransitionPreview(); return }
         if wantsPlayback || player.timeControlStatus != .paused {
             pausePlayback()
             let stoppedAt = player.currentTime().seconds
@@ -9471,7 +9967,8 @@ struct EditorView: View {
             snapshot.clips = draft.applying(to: snapshot.clips)
             snapshot.canvas = draft.ratio
         }
-        let directEditing = colorDraft != nil || canvasDraft != nil
+        if let draft = transitionDraft { snapshot.clips = draft.applying(to: snapshot.clips) }
+        let directEditing = colorDraft != nil || canvasDraft != nil || transitionDraft != nil
         if !directEditing { snapshot.clips = PreviewClipOptimizer.coalesced(snapshot.clips) }
         previewTask = Task { @MainActor in
             do {
@@ -9498,7 +9995,12 @@ struct EditorView: View {
                         MainActor.assumeIsolated {
                             guard !previewLoading, !isSeeking, time.seconds.isFinite else { return }
                             if wantsPlayback && player.timeControlStatus == .playing {
-                                playhead = min(project.duration, max(0, time.seconds))
+                                if let range = transitionPlaybackRange, time.seconds >= range.upperBound - 0.025 {
+                                    playhead = range.lowerBound
+                                    seekPreview(playAfter: true)
+                                } else {
+                                    playhead = min(project.duration, max(0, time.seconds))
+                                }
                             }
                         }
                     }
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index 368c3e1270a75e82da072e6f9734105489887694..97444866febda082d2dd5cfc0cd26ad9ec6781d1 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -6,6 +6,144 @@ import CoreImage
 @testable import VideoEditApp
 
 final class ProjectModelTests: XCTestCase {
+    func testTransitionCatalogAndDraftPreserveTimeline() throws {
+        XCTAssertEqual(TransitionCatalog.entries.count, 48)
+        XCTAssertEqual(Set(TransitionCatalog.entries.map(\.id)).count, 48)
+        let legacy = ["fade_black","fade_white","slide_left","slide_right","slide_up","slide_down","zoom","blur","spin","wipe"]
+        XCTAssertTrue(legacy.allSatisfy { TransitionCatalog.byID[$0] != nil })
+        XCTAssertTrue(TransitionCatalog.filtered(category:"전체",search:"디졸브",favorites:[]).contains { $0.id == "dissolve" })
+        XCTAssertEqual(TransitionCatalog.filtered(category:"즐겨찾기",search:"",favorites:["glitch"]).map(\.id), ["glitch"])
+
+        var a = EditClip(fileName:"a",sourceDuration:5,start:1,end:4)
+        let b = EditClip(fileName:"b",sourceDuration:4,end:4)
+        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
+        a.tintFilter = "warm"
+        a.transitionOut = "fade_black"; a.transitionTarget = b.id; a.transitionDuration = 0.6
+        let source = [a,b,c]
+        let existing = try XCTUnwrap(TransitionTiming.resolved(source)[0])
+        var draft = TransitionEditDraft(left:a,right:b,existing:existing)
+        XCTAssertEqual(draft.applying(to:source),source)
+        draft.kind = "slide_left"; draft.before = 0.7; draft.after = 0.25
+        let edited = draft.applying(to:source)
+        XCTAssertEqual(edited[0].transitionTarget,b.id)
+        XCTAssertEqual(edited[0].transitionBefore,0.7)
+        XCTAssertEqual(edited[0].transitionAfter,0.25)
+        XCTAssertEqual(edited[0].tintFilter,"warm")
+        XCTAssertEqual(edited[0].start,a.start)
+        XCTAssertEqual(edited[0].end,a.end)
+        XCTAssertEqual(edited[1],b)
+        XCTAssertEqual(edited[2],c)
+        XCTAssertEqual(edited.map(\.duration),source.map(\.duration))
+        XCTAssertEqual(try JSONDecoder().decode([EditClip].self,from:JSONEncoder().encode(edited)), edited)
+        XCTAssertEqual(draft.applying(to:[b,a,c]), [b,a,c])
+        draft.allBoundaries = true
+        let all = draft.applying(to:source)
+        XCTAssertEqual(all[1].transitionTarget,c.id)
+        XCTAssertNil(all[2].transitionTarget)
+        draft.kind = nil
+        XCTAssertTrue(draft.applying(to:all).allSatisfy { $0.transitionOut == nil })
+    }
+
+    func testTransitionTimingClampsAndAvoidsAdjacentOverlap() throws {
+        var a = EditClip(fileName:"a",sourceDuration:3,end:3)
+        var b = EditClip(fileName:"b",sourceDuration:1,end:1)
+        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
+        a.transitionOut = "dissolve"; a.transitionTarget = b.id
+        a.transitionBefore = 8; a.transitionAfter = 1
+        b.transitionOut = "zoom"; b.transitionTarget = c.id
+        b.transitionBefore = 1; b.transitionAfter = 0
+        let timings = TransitionTiming.resolved([a,b,c])
+        let first = try XCTUnwrap(timings[0]), second = try XCTUnwrap(timings[1])
+        XCTAssertEqual(first.before,3,accuracy:0.001)
+        XCTAssertEqual(first.after+second.before,1,accuracy:0.001)
+        XCTAssertEqual(second.after,0)
+        a.transitionBefore = .nan
+        XCTAssertEqual(TransitionTiming.raw(left:a,right:b)?.before,0)
+        a.transitionTarget = c.id
+        XCTAssertNil(TransitionTiming.raw(left:a,right:b))
+    }
+
+    func testAllTransitionRenderersPreserveEndpointsAndOpaqueFrames() throws {
+        let bounds = CGRect(x:0,y:0,width:64,height:36)
+        let a = CIImage(color:CIColor(red:1,green:0.1,blue:0.2)).cropped(to:bounds)
+        let b = CIImage(color:CIColor(red:0.2,green:0.8,blue:1)).cropped(to:bounds)
+        let context = CIContext(options:[.useSoftwareRenderer:true])
+        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
+        func pixels(_ image: CIImage) -> [UInt8] {
+            var data = [UInt8](repeating:0,count:64*36*4)
+            data.withUnsafeMutableBytes { bytes in
+                if let buffer = bytes.baseAddress {
+                    context.render(image,toBitmap:buffer,rowBytes:64*4,bounds:bounds,format:.RGBA8,colorSpace:space)
+                }
+            }
+            return data
+        }
+        let original = pixels(a), destination = pixels(b)
+        for entry in TransitionCatalog.entries {
+            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:0)),original,entry.id)
+            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:1)),destination,entry.id)
+            for progress in [0.15,0.5,0.85] {
+                let data = pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:progress))
+                let opaque = stride(from:3,to:data.count,by:4).filter { data[$0] >= 250 }.count
+                XCTAssertGreaterThan(opaque,Int(64*36*0.98),entry.id)
+                if entry.id != "fade_black" {
+                    let nonBlack = stride(from:0,to:data.count,by:4).filter { max(data[$0],max(data[$0+1],data[$0+2])) > 20 }.count
+                    XCTAssertGreaterThan(nonBlack,Int(64*36*0.98),entry.id)
+                }
+            }
+        }
+    }
+
+    @MainActor
+    func testDissolveUsesBothClipsWithoutChangingProjectDuration() async throws {
+        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
+        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
+        defer { try? FileManager.default.removeItem(at:directory) }
+        let library = ProjectLibrary(documentsDirectory:directory)
+        var project = EditProject(name:"전환 검증",clips:[])
+        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
+        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
+        for (name,color) in [("a.mp4",UIColor.red),("b.mp4",UIColor.blue)] {
+            let image = UIGraphicsImageRenderer(size:CGSize(width:64,height:36)).image { ctx in
+                color.setFill(); ctx.fill(CGRect(x:0,y:0,width:64,height:36))
+            }
+            _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:folder.appendingPathComponent(name))
+        }
+        let a = EditClip(fileName:"a.mp4",sourceDuration:3,end:3)
+        let b = EditClip(fileName:"b.mp4",sourceDuration:3,end:3)
+        var draft = TransitionEditDraft(left:a,right:b,existing:nil)
+        draft.kind = "dissolve"; draft.before = 0.4; draft.after = 0.4
+        project.clips = draft.applying(to:[a,b])
+        let result = try await CompositionBuilder.make(project:project,library:library,quality:.p720)
+        let duration = try await result.composition.load(.duration)
+        XCTAssertEqual(duration.seconds,6,accuracy:0.05)
+        func center(_ image: CGImage) throws -> [UInt8] {
+            let sample = try XCTUnwrap(image.cropping(to:CGRect(x:CGFloat(image.width/2),y:CGFloat(image.height/2),width:1,height:1)))
+            var rgba = [UInt8](repeating:0,count:4)
+            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
+                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
+                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
+                ctx.draw(sample,in:CGRect(x:0,y:0,width:1,height:1)); return true
+            }
+            XCTAssertTrue(ok)
+            return rgba
+        }
+        for seconds in [2.9,3.0,3.1] {
+            let image = try await EditorPausedFrameRenderer.shared.frame(asset:result.composition,videoComposition:result.videoComposition,time:seconds)
+            let rgba = try center(image)
+            XCTAssertGreaterThan(rgba[0],65)
+            XCTAssertGreaterThan(rgba[2],65)
+        }
+        let generator = AVAssetImageGenerator(asset:result.composition)
+        generator.videoComposition = result.videoComposition
+        generator.requestedTimeToleranceBefore = .zero
+        generator.requestedTimeToleranceAfter = .zero
+        let (rendered,_) = try await generator.image(at:CMTime(seconds:3,preferredTimescale:600))
+        let rgba = try center(rendered)
+        XCTAssertGreaterThan(rgba[0],65)
+        XCTAssertGreaterThan(rgba[2],65)
+    }
+
     func testColorHistoryAndSelectedClipScope() throws {
         let ids = ColorFilterCatalog.entries.map(\.id)
         var recent: [String] = []
'''),
    ('remote', '92233e1 최신 원격 코드', r'''diff --git a/ios/VideoEditApp.xcodeproj/project.pbxproj b/ios/VideoEditApp.xcodeproj/project.pbxproj
index 66d63acf66bb8817dd0742d70d4372d9a6270ea3..1045917e9f8e8596e40623bbdd74990d16913a0c 100644
--- a/ios/VideoEditApp.xcodeproj/project.pbxproj
+++ b/ios/VideoEditApp.xcodeproj/project.pbxproj
@@ -11,6 +11,7 @@
 		A00000000000000000000025 /* ColorFilters.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000025 /* ColorFilters.swift */; };
 		A00000000000000000000023 /* VideoEffectSampleCache.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000023 /* VideoEffectSampleCache.swift */; };
 		A00000000000000000000024 /* EffectSample.mp4 in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000024 /* EffectSample.mp4 */; };
+		A00000000000000000000029 /* TransitionSampleB.mp4 in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000029 /* TransitionSampleB.mp4 */; };
 		A00000000000000000000020 /* StickerPack.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000020 /* StickerPack.swift */; };
 		A00000000000000000000021 /* StickerPackArtwork.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000021 /* StickerPackArtwork.swift */; };
 		A00000000000000000000022 /* StickerPack.json in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000022 /* StickerPack.json */; };
@@ -45,6 +46,7 @@
 		B00000000000000000000025 /* ColorFilters.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ColorFilters.swift; sourceTree = "<group>"; };
 		B00000000000000000000023 /* VideoEffectSampleCache.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = VideoEffectSampleCache.swift; sourceTree = "<group>"; };
 		B00000000000000000000024 /* EffectSample.mp4 */ = {isa = PBXFileReference; lastKnownFileType = file.mp4; path = EffectSample.mp4; sourceTree = "<group>"; };
+		B00000000000000000000029 /* TransitionSampleB.mp4 */ = {isa = PBXFileReference; lastKnownFileType = file.mp4; path = TransitionSampleB.mp4; sourceTree = "<group>"; };
 		B00000000000000000000020 /* StickerPack.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPack.swift; sourceTree = "<group>"; };
 		B00000000000000000000021 /* StickerPackArtwork.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPackArtwork.swift; sourceTree = "<group>"; };
 		B00000000000000000000022 /* StickerPack.json */ = {isa = PBXFileReference; lastKnownFileType = text.json; path = StickerPack.json; sourceTree = "<group>"; };
@@ -88,6 +90,7 @@
 				ABCDEF000000000000000002,
 				B00000000000000000000022 /* StickerPack.json */,
 				B00000000000000000000024 /* EffectSample.mp4 */,
+				B00000000000000000000029 /* TransitionSampleB.mp4 */,
 			);
 			path = VideoEditApp;
 			sourceTree = "<group>";
@@ -231,6 +234,7 @@
 				ABCDEF000000000000000001,
 				A00000000000000000000022 /* StickerPack.json in Resources */,
 				A00000000000000000000024 /* EffectSample.mp4 in Resources */,
+				A00000000000000000000029 /* TransitionSampleB.mp4 in Resources */,
 			);
 			runOnlyForDeploymentPostprocessing = 0;
 		};
diff --git a/ios/VideoEditApp/Media/CompositionBuilder.swift b/ios/VideoEditApp/Media/CompositionBuilder.swift
index 746beb34bf8d46236d3daa9359051f1f31a6da9c..c6bfe774837791f1d5a7bfb085ad26ca5b5f79c2 100644
--- a/ios/VideoEditApp/Media/CompositionBuilder.swift
+++ b/ios/VideoEditApp/Media/CompositionBuilder.swift
@@ -9,6 +9,59 @@ struct CompositionResult {
 }
 
 enum CompositionBuilder {
+    // 영상 전환용 보조 트랙은 원래 비디오/오디오 트랙에 손대지 않습니다.
+    // 잘라낸 미디어를 노출하지 않도록 상대 클립의 첫/마지막 프레임을 해당 구간에 유지합니다.
+    @MainActor
+    private static func makeTransitionSpans(composition: AVMutableComposition, media: [TransitionTrackMedia],
+                                           timings: [TransitionTiming?]) async throws -> [FrameTransition] {
+        guard timings.contains(where: { ($0?.duration ?? 0) > 0.001 }) else { return [] }
+        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
+            throw ExportError.cannotCreateTrack
+        }
+        var result: [FrameTransition] = []
+        var previousEnd = CMTime.zero
+        for (index, timing) in timings.enumerated() {
+            try Task.checkCancellation()
+            guard let timing, index+1 < media.count else { continue }
+            let left = media[index], right = media[index+1], cut = right.range.start
+            let from = CMTimeMaximum(previousEnd, CMTimeMaximum(left.range.start, cut - CMTime(seconds: timing.before, preferredTimescale: 600)))
+            let to = CMTimeMinimum(right.range.end, cut + CMTime(seconds: timing.after, preferredTimescale: 600))
+            let hasBefore = from < cut, hasAfter = cut < to
+            if hasBefore {
+                let range = CMTimeRange(start: from, end: cut)
+                let other = try await heldTransitionPlane(right, at: range, first: true, track: track)
+                result.append(FrameTransition(range: range, other: other, kind: timing.kind,
+                                              primaryIsIncoming: false, progressFrom: 0, progressTo: hasAfter ? 0.5 : 1))
+            }
+            if hasAfter {
+                let range = CMTimeRange(start: cut, end: to)
+                let other = try await heldTransitionPlane(left, at: range, first: false, track: track)
+                result.append(FrameTransition(range: range, other: other, kind: timing.kind,
+                                              primaryIsIncoming: true, progressFrom: hasBefore ? 0.5 : 0, progressTo: 1))
+            }
+            if hasBefore || hasAfter { previousEnd = to }
+        }
+        return result
+    }
+
+    @MainActor
+    private static func heldTransitionPlane(_ media: TransitionTrackMedia, at range: CMTimeRange, first: Bool,
+                                            track: AVMutableCompositionTrack) async throws -> FramePlane {
+        let base = media.plane
+        let frame = (try? await media.source.load(.minFrameDuration)) ?? CMTime(value: 1, timescale: 30)
+        let nativeFrame = frame.seconds.isFinite && frame.seconds > 0 ? frame : CMTime(value: 1, timescale: 30)
+        let amount = CMTimeMinimum(base.sourceRange.duration, nativeFrame)
+        let start = first ? base.sourceRange.start : base.sourceRange.end - amount
+        let source = CMTimeRange(start: start, duration: amount)
+        try track.insertTimeRange(source, of: media.source, at: range.start)
+        track.scaleTimeRange(CMTimeRange(start: range.start, duration: amount), toDuration: range.duration)
+        return FramePlane(track: track.trackID, transform: base.transform, clip: base.clip, start: range.start.seconds,
+                          sourceURL: base.sourceURL, sourceRange: source, sourceSize: base.sourceSize,
+                          backgroundImage: base.backgroundImage, lut: base.lut, rgbCurveData: base.rgbCurveData, hslData: base.hslData,
+                          sourcePlaybackRate: amount.seconds / max(0.001, range.duration.seconds),
+                          effectLocalTime: first ? 0 : max(0, base.clip.duration - 1.0/600))
+    }
+
     static func validatedClips(_ clips: [EditClip]) throws -> [EditClip] {
         guard !clips.isEmpty else { throw ExportError.noClips }
         for clip in clips {
@@ -71,11 +124,12 @@ enum CompositionBuilder {
 
         let audioParameters = AVMutableAudioMixInputParameters(track: audioTrack)
         var planes: [CMPersistentTrackID: [FramePlane]] = [:]
+        var transitionMedia: [TransitionTrackMedia] = []
         var linkedOriginalAudio: [AudioCue] = []
         var cursor = CMTime.zero
         var instructions: [AVMutableVideoCompositionInstruction] = []
 
-        for (clipIndex, clip) in usableClips.enumerated() {
+        for clip in usableClips {
             try Task.checkCancellation()
             let url = library.mediaURL(for: clip, projectID: project.id)
             guard FileManager.default.fileExists(atPath: url.path) else {
@@ -138,12 +192,6 @@ enum CompositionBuilder {
                 .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
 
             let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
-            let previous = clipIndex > 0 ? usableClips[clipIndex - 1] : nil
-            let incoming = previous?.transitionTarget == clip.id ? previous?.transitionOut : nil
-            let next = clipIndex + 1 < usableClips.count ? usableClips[clipIndex + 1] : nil
-            let outgoing = clip.transitionTarget == next?.id ? clip.transitionOut : nil
-            let inDuration = incoming == nil ? 0 : min(max(0, previous?.transitionAfter ?? (min(previous?.transitionDuration ?? 0.6, clip.duration, previous?.duration ?? 0) / 2)), clip.duration)
-            let outDuration = outgoing == nil ? 0 : min(max(0, clip.transitionBefore ?? (min(clip.transitionDuration ?? 0.6, clip.duration, next?.duration ?? 0) / 2)), clip.duration)
             var backgroundImage: CIImage?
             if clip.backdrop == "image", let name = clip.backgroundFile {
                 let url = library.projectFile(name, projectID: project.id)
@@ -158,7 +206,10 @@ enum CompositionBuilder {
                 guard FileManager.default.fileExists(atPath: url.path) else { throw CompositionError.missingMedia(name) }
                 return try CubeLUT.parse(Data(contentsOf: url))
             }
-            planes[videoTrack.trackID, default: []].append(FramePlane(track: videoTrack.trackID, transform: transform, clip: clip, start: cursor.seconds, sourceURL: url, sourceRange: sourceRange, sourceSize: naturalSize, backgroundImage: backgroundImage, lut: lut, rgbCurveData: clip.rgbCurves?.cube(), hslData: clip.hslAdjustments?.cube(), incomingTransition: incoming, outgoingTransition: outgoing, inDuration: inDuration, outDuration: outDuration))
+            let plane = FramePlane(track: videoTrack.trackID, transform: transform, clip: clip, start: cursor.seconds, sourceURL: url, sourceRange: sourceRange, sourceSize: naturalSize, backgroundImage: backgroundImage, lut: lut, rgbCurveData: clip.rgbCurves?.cube(), hslData: clip.hslAdjustments?.cube())
+            planes[videoTrack.trackID, default: []].append(plane)
+            transitionMedia.append(TransitionTrackMedia(source: sourceVideo, plane: plane,
+                                                        range: CMTimeRange(start: cursor, duration: outputDuration)))
             layerInstruction.setTransform(transform, at: cursor)
             let tint: CGColor?
             switch clip.tintFilter {
@@ -207,6 +258,8 @@ enum CompositionBuilder {
             cursor = CMTimeAdd(cursor, outputDuration)
         }
 
+        let transitionSpans = try await makeTransitionSpans(composition: composition, media: transitionMedia,
+                                                              timings: TransitionTiming.resolved(usableClips))
         var pipAudio: [AVAudioMixInputParameters] = []
         var pipLayers: [(range: CMTimeRange, instruction: AVMutableVideoCompositionLayerInstruction)] = []
         for (index, layer) in (project.videoLayers ?? []).enumerated() {
@@ -282,7 +335,7 @@ enum CompositionBuilder {
                 let end = CMTimeRangeGetEnd(base.timeRange)
                 let edges = ([start, end] + pipLayers.flatMap { [$0.range.start, CMTimeRangeGetEnd($0.range)] })
                     .filter { $0 >= start && $0 <= end }.sorted()
-                return zip(edges, edges.dropFirst()).compactMap { from, to in
+                return zip(edges, edges.dropFirst()).compactMap { from, to -> AVMutableVideoCompositionInstruction? in
                     guard from < to else { return nil }
                     let part = AVMutableVideoCompositionInstruction()
                     part.timeRange = CMTimeRange(start: from, end: to)
@@ -320,16 +373,23 @@ enum CompositionBuilder {
             || (project.videoLayers ?? []).contains { $0.circleMask == true || $0.greenScreen == true || $0.motion != nil }
         if needsEffects {
             videoComposition.customVideoCompositorClass = FrameCompositor.self
-            videoComposition.instructions = try instructions.map { part in
-                let start = part.timeRange.start.seconds
-                let active = part.layerInstructions.reversed().compactMap { layer in
-                    planes[layer.trackID]?.last(where: { $0.start <= start + 0.0000001 })
-                }
-                // 커스텀 합성은 원본 영상 트랙이 반드시 있어야 합니다.
-                guard active.contains(where: { $0.pip == nil }) else {
-                    throw CompositionError.missingCompositionFrame(start)
+            videoComposition.instructions = try instructions.flatMap { part -> [FrameInstruction] in
+                let range = part.timeRange
+                let edges = ([range.start, range.end] + transitionSpans.flatMap { [$0.range.start, $0.range.end] })
+                    .filter { $0 >= range.start && $0 <= range.end }.sorted()
+                return try zip(edges, edges.dropFirst()).compactMap { from, to -> FrameInstruction? in
+                    guard from < to else { return nil }
+                    let start = from.seconds
+                    let active = part.layerInstructions.reversed().compactMap { layer in
+                        planes[layer.trackID]?.last(where: { $0.start <= start + 0.0000001 })
+                    }
+                    guard active.contains(where: { $0.pip == nil }) else {
+                        throw CompositionError.missingCompositionFrame(start)
+                    }
+                    let transition = transitionSpans.first { CMTimeRangeContainsTime($0.range, time: from) }
+                    return FrameInstruction(range: CMTimeRange(start: from, end: to), planes: active,
+                                            artwork: artwork, duration: cursor.seconds, transition: transition)
                 }
-                return FrameInstruction(range: part.timeRange, planes: active, artwork: artwork, duration: cursor.seconds)
             }
         } else {
             videoComposition.instructions = instructions
@@ -527,10 +587,28 @@ private struct FramePlane {
     var lut: CubeLUT? = nil
     var rgbCurveData: Data? = nil
     var hslData: Data? = nil
-    var incomingTransition: String? = nil
-    var outgoingTransition: String? = nil
-    var inDuration: Double = 0
-    var outDuration: Double = 0
+    var sourcePlaybackRate: Double? = nil
+    var effectLocalTime: Double? = nil
+}
+
+private struct TransitionTrackMedia {
+    let source: AVAssetTrack
+    let plane: FramePlane
+    let range: CMTimeRange
+}
+
+private struct FrameTransition {
+    let range: CMTimeRange
+    let other: FramePlane
+    let kind: String
+    let primaryIsIncoming: Bool
+    let progressFrom: Double
+    let progressTo: Double
+
+    func progress(at time: Double) -> Double {
+        let fraction = min(1,max(0,(time-range.start.seconds)/max(0.001,range.duration.seconds)))
+        return progressFrom + (progressTo-progressFrom)*fraction
+    }
 }
 
 private struct FrameArtwork {
@@ -547,12 +625,173 @@ private final class FrameInstruction: NSObject, AVVideoCompositionInstructionPro
     var enablePostProcessing: Bool { true }
     var containsTweening: Bool { true }
     var passthroughTrackID: CMPersistentTrackID { kCMPersistentTrackID_Invalid }
-    var requiredSourceTrackIDs: [NSValue]? { planes.map { NSNumber(value: $0.track) } }
-    init(range: CMTimeRange, planes: [FramePlane], artwork: [FrameArtwork], duration: Double) {
+    let transition: FrameTransition?
+    var allPlanes: [FramePlane] { planes + (transition.map { [$0.other] } ?? []) }
+    var requiredSourceTrackIDs: [NSValue]? { allPlanes.map { NSNumber(value: $0.track) } }
+    init(range: CMTimeRange, planes: [FramePlane], artwork: [FrameArtwork], duration: Double,
+         transition: FrameTransition? = nil) {
         timeRange = range
         self.planes = planes
         self.artwork = artwork
         self.duration = duration
+        self.transition = transition
+    }
+}
+
+// 실제 합성과 샘플 목록에서 같은 두 프레임 전환 함수를 사용합니다.
+enum TransitionRenderer {
+    static func render(_ kind: String, from a: CIImage, to b: CIImage, bounds: CGRect, progress: Double) -> CIImage {
+        guard progress.isFinite, bounds.width > 0, bounds.height > 0 else { return a.cropped(to: bounds) }
+        let p = CGFloat(min(1,max(0,progress)))
+        if p <= 0 { return a.cropped(to: bounds) }
+        if p >= 1 { return b.cropped(to: bounds) }
+        let t = p * p * (3 - 2 * p)
+        let peak = sin(p * .pi)
+        let w = bounds.width, h = bounds.height
+        let center = CIVector(x: bounds.midX, y: bounds.midY)
+
+        func solid(_ color: CIColor) -> CIImage { CIImage(color: color).cropped(to: bounds) }
+        func maskBlend(_ foreground: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
+            foreground.applyingFilter("CIBlendWithMask", parameters: [
+                kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
+            ]).cropped(to: bounds)
+        }
+        func blend(_ first: CIImage, _ second: CIImage, _ amount: CGFloat) -> CIImage {
+            let value = min(1,max(0,amount))
+            return maskBlend(second, over: first, mask: solid(CIColor(red: value, green: value, blue: value)))
+        }
+        func moved(_ image: CIImage, x: CGFloat, y: CGFloat) -> CIImage {
+            image.transformed(by: CGAffineTransform(translationX: x, y: y))
+        }
+        func transformed(_ image: CIImage, scale: CGFloat, angle: CGFloat = 0) -> CIImage {
+            image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY)
+                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
+                .concatenating(CGAffineTransform(rotationAngle: angle))
+                .concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY)))
+        }
+        func rectMask(_ rect: CGRect) -> CIImage {
+            solid(.white).cropped(to: rect.intersection(bounds)).composited(over: solid(.black)).cropped(to: bounds)
+        }
+        func reveal(_ rect: CGRect) -> CIImage { maskBlend(b, over: a, mask: rectMask(rect)) }
+        func gradientMask(_ point0: CIVector, _ point1: CIVector) -> CIImage? {
+            CIFilter(name: "CILinearGradient", parameters: ["inputPoint0":point0,"inputPoint1":point1,
+                "inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage?.cropped(to: bounds)
+        }
+        func effect(_ image: CIImage, _ name: String, _ params: [String: Any]) -> CIImage {
+            image.clampedToExtent().applyingFilter(name, parameters: params).cropped(to: bounds)
+        }
+        func direction(_ id: String) -> CGPoint {
+            if id.hasSuffix("diagonal") { return CGPoint(x: -w, y: h) }
+            if id.hasSuffix("left") { return CGPoint(x: -w,y: 0) }
+            if id.hasSuffix("right") { return CGPoint(x: w,y: 0) }
+            if id.hasSuffix("up") { return CGPoint(x: 0,y: h) }
+            return CGPoint(x: 0,y: -h)
+        }
+        if kind.hasPrefix("slide_") || kind.hasPrefix("cover_") || kind.hasPrefix("reveal_") {
+            let d = direction(kind)
+            let old = moved(a, x: d.x * t, y: d.y * t)
+            let new = moved(b, x: -d.x * (1-t), y: -d.y * (1-t))
+            if kind.hasPrefix("cover_") { return new.composited(over: a).cropped(to: bounds) }
+            if kind.hasPrefix("reveal_") { return old.composited(over: b).cropped(to: bounds) }
+            // 대각선 이동의 빈 모서리도 검정 대신 다음 장면으로 채웁니다.
+            return new.composited(over: old.composited(over: b)).cropped(to: bounds)
+        }
+        switch kind {
+        case "fade_black", "fade_white", "fade_gray":
+            let color: CIColor = kind == "fade_black" ? .black : (kind == "fade_white" ? .white : CIColor(red: 0.5,green: 0.5,blue: 0.5))
+            let middle = solid(color)
+            return p < 0.5 ? blend(a,middle,p*2) : blend(middle,b,(p-0.5)*2)
+        case "flash", "soft_flash", "film_burn":
+            let light: CIColor = kind == "film_burn" ? CIColor(red: 1, green: 0.68, blue: 0.28) : .white
+            let amount = kind == "flash" ? pow(peak, 10) : (kind == "film_burn" ? pow(peak,3)*0.72 : peak*0.55)
+            return blend(blend(a,b,t),solid(light),amount)
+        case "wipe": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w*t,height: h))
+        case "wipe_right": return reveal(CGRect(x: bounds.maxX-w*t,y: bounds.minY,width: w*t,height: h))
+        case "wipe_up": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w,height: h*t))
+        case "wipe_down": return reveal(CGRect(x: bounds.minX,y: bounds.maxY-h*t,width: w,height: h*t))
+        case "split_horizontal": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.minY,width: w*t,height: h))
+        case "split_vertical": return reveal(CGRect(x: bounds.minX,y: bounds.midY-h*t/2,width: w,height: h*t))
+        case "box_open": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.midY-h*t/2,width: w*t,height: h*t))
+        case "wipe_soft", "wipe_diagonal":
+            let soft = max(1, w * (kind == "wipe_soft" ? 0.14 : 0.014))
+            let diagonal: CGFloat = kind == "wipe_diagonal" ? 1 : 0
+            let span = w + h * diagonal
+            let edge = bounds.minX + t * (span + soft) - soft/2
+            let start = CIVector(x: edge-soft/2,y: bounds.minY)
+            let end = CIVector(x: edge+soft/2,y: bounds.minY + soft*diagonal)
+            if let mask = gradientMask(start,end) { return maskBlend(b,over:a,mask:mask) }
+            return blend(a,b,t)
+        case "iris_open","iris_close":
+            let radius = hypot(w,h)/2
+            let r = max(0, radius * (kind == "iris_open" ? t : 1-t))
+            let edge = max(1, min(w,h)/100)
+            let first: CIColor = kind == "iris_open" ? .white : .black
+            let last: CIColor = kind == "iris_open" ? .black : .white
+            if let mask = CIFilter(name: "CIRadialGradient", parameters: [
+                "inputCenter":center,"inputRadius0":max(0,r-edge),"inputRadius1":r+edge,
+                "inputColor0":first,"inputColor1":last])?.outputImage {
+                return maskBlend(b,over:a,mask:mask.cropped(to:bounds))
+            }
+            return blend(a,b,t)
+        case "diamond":
+            let side = (w+h) / sqrt(2) * t
+            let square = CIImage(color: .white).cropped(to: CGRect(x: -side/2,y: -side/2,width: side,height: side))
+                .transformed(by: CGAffineTransform(rotationAngle: .pi/4).concatenating(CGAffineTransform(translationX: bounds.midX,y: bounds.midY)))
+            return maskBlend(b,over:a,mask:square.composited(over:solid(.black)).cropped(to:bounds))
+        case "blinds_vertical","blinds_horizontal","checker":
+            let columns = kind == "blinds_horizontal" ? 1 : (kind == "checker" ? 6 : 10)
+            let rows = kind == "blinds_vertical" ? 1 : (kind == "checker" ? 4 : 10)
+            let cellW = w/CGFloat(columns), cellH = h/CGFloat(rows)
+            var output = a
+            for row in 0..<rows {
+                for col in 0..<columns {
+                    let x = bounds.minX + CGFloat(col)*cellW, y = bounds.minY + CGFloat(row)*cellH
+                    let amount = kind == "checker" ? min(1,max(0,t*1.4 - ((row+col)%2 == 0 ? 0 : 0.4))) : t
+                    let rect = CGRect(x: x,y: y,width: cellW*(kind == "blinds_horizontal" ? 1 : amount),
+                                      height: cellH*(kind == "blinds_vertical" ? 1 : kind == "checker" ? amount : t))
+                    if rect.width > 0, rect.height > 0 { output = b.cropped(to:rect).composited(over:output) }
+                }
+            }
+            return output.cropped(to:bounds)
+        case "zoom","zoom_out","zoom_cross","spin","spin_reverse","spin_zoom":
+            let base = blend(a,b,t)
+            if kind == "zoom" {
+                return blend(transformed(a,scale:1+0.35*t).composited(over:base), transformed(b,scale:0.65+0.35*t).composited(over:base),t)
+            }
+            if kind == "zoom_out" {
+                return blend(transformed(a,scale:1-0.28*t).composited(over:base),transformed(b,scale:1+0.55*(1-t)).composited(over:base),t)
+            }
+            if kind == "zoom_cross" {
+                return blend(transformed(a,scale:1+0.8*t).composited(over:base),transformed(b,scale:1+0.8*(1-t)).composited(over:base),t)
+            }
+            let sign: CGFloat = kind == "spin_reverse" ? -1 : 1
+            let angle = kind == "spin_zoom" ? CGFloat.pi : CGFloat.pi/2
+            let scale = 1 + 0.6*peak
+            let old = transformed(a,scale:scale,angle:sign*angle*t).composited(over:base)
+            let new = transformed(b,scale:scale,angle:-sign*angle*(1-t)).composited(over:base)
+            return blend(old,new,t)
+        case "blur","motion_blur_x","motion_blur_y","pixel","ripple","shake","glitch":
+            let base = blend(a,b,t)
+            let radius = max(1,min(w,h)*0.075*peak)
+            if kind == "blur" { return effect(base,"CIGaussianBlur",[kCIInputRadiusKey:radius]) }
+            if kind.hasPrefix("motion_blur") {
+                return effect(base,"CIMotionBlur",[kCIInputRadiusKey:radius*1.7,"inputAngle":kind == "motion_blur_x" ? 0.0 : Double.pi/2])
+            }
+            if kind == "pixel" { return effect(base,"CIPixellate",["inputCenter":center,"inputScale":1+radius]) }
+            if kind == "ripple" {
+                return effect(base,"CIBumpDistortion",["inputCenter":center,"inputRadius":hypot(w,h)*0.6,"inputScale":0.7*peak])
+            }
+            let shift = sin(p * .pi * 19)*w*0.045*peak
+            let vertical = cos(p * .pi * 15)*h*0.025*peak
+            let shaken = moved(transformed(base,scale:1+0.14*peak),x:shift,y:vertical).composited(over:base)
+            if kind == "shake" { return shaken.cropped(to:bounds) }
+            let red = moved(shaken.applyingFilter("CIColorMatrix",parameters:[
+                "inputGVector":CIVector(x:0,y:0,z:0,w:0),"inputBVector":CIVector(x:0,y:0,z:0,w:0)]), x:radius*0.5,y:0)
+            let cyan = shaken.applyingFilter("CIColorMatrix",parameters:["inputRVector":CIVector(x:0,y:0,z:0,w:0)])
+            let rgb = red.applyingFilter("CIAdditionCompositing",parameters:[kCIInputBackgroundImageKey:cyan]).cropped(to:bounds)
+            return blend(shaken,rgb,peak*0.75)
+        default: return blend(a,b,t)
+        }
     }
 }
 
@@ -1107,136 +1346,122 @@ private enum FrameRenderPipeline {
         return image.transformed(by: transform).cropped(to: CGRect(origin: .zero, size: size))
     }
 
+    private static func preparedImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
+                                      colorOverrides: [UUID: ResolvedPreviewColor]) -> CIImage {
+        // AVFoundation과 AVAssetImageGenerator는 원본보다 작은 버퍼를 반환할 수 있습니다.
+        // transform을 계산한 트랙의 naturalSize 좌표계로 먼저 맞춥니다.
+        var image = normalize(source, to: plane.sourceSize)
+        let sourceBounds = image.extent
+        if let cube = plane.chromaData {
+            image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
+        }
+        if let override = colorOverrides[plane.clip.id] {
+            image = ColorFilterRenderer.render(override.grade, image: image, bounds: sourceBounds,
+                                               lut: override.lut, hslData: override.hsl, curveData: override.curve)
+        } else {
+            image = ColorFilterRenderer.render(ClipColorGrade(plane.clip), image: image, bounds: sourceBounds,
+                                               lut: plane.lut, hslData: plane.hslData, curveData: plane.rgbCurveData)
+        }
+        let localTime = plane.effectLocalTime ?? max(0, time - plane.start)
+        for activeEffect in plane.clip.allEffects {
+            let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
+            let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
+            guard localTime >= effectStart, localTime < effectEnd, activeEffect.intensity > 0 else { continue }
+            image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
+                                              time: localTime - effectStart, duration: effectEnd - effectStart,
+                                              intensity: activeEffect.intensity, timelineTime: time)
+        }
+        image = image.cropped(to: sourceBounds)
+        let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
+        let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
+        image = image.transformed(by: flipSource.concatenating(plane.transform).concatenating(flipCanvas))
+        return image
+    }
+
+    private static func mainImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
+                                  colorOverrides: [UUID: ResolvedPreviewColor]) -> CIImage {
+        var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
+                                  colorOverrides: colorOverrides)
+        var output = CIImage(color: .black).cropped(to: bounds)
+        if plane.clip.backdrop == "image", let background = plane.backgroundImage, background.extent.width > 0, background.extent.height > 0 {
+            let rect = background.extent
+            let factor = max(bounds.width / rect.width, bounds.height / rect.height)
+            output = background.transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY).scaledThenCentered(factor, bounds)).cropped(to: bounds)
+        } else if plane.clip.backdrop == "blur" {
+            let box = image.extent
+            let factor = max(bounds.width/box.width, bounds.height/box.height)
+            output = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
+                .scaledThenCentered(factor, bounds)).clampedToExtent().applyingGaussianBlur(sigma: bounds.width/40).cropped(to: bounds)
+        } else if let background = plane.clip.backdrop, background.hasPrefix("gradient_") {
+            let colors: (CIColor, CIColor)
+            switch background {
+            case "gradient_sunset": colors = (CIColor(red: 1, green: 0.48, blue: 0.36), CIColor(red: 0.52, green: 0.26, blue: 0.68))
+            case "gradient_ocean": colors = (CIColor(red: 0.16, green: 0.38, blue: 0.68), CIColor(red: 0.25, green: 0.75, blue: 0.72))
+            case "gradient_mint": colors = (CIColor(red: 0.63, green: 0.87, blue: 0.76), CIColor(red: 0.35, green: 0.59, blue: 0.76))
+            default: colors = (CIColor(red: 0.75, green: 0.68, blue: 0.95), CIColor(red: 0.97, green: 0.77, blue: 0.85))
+            }
+            output = CIFilter(name: "CILinearGradient", parameters: [
+                "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: bounds.width, y: bounds.height),
+                "inputColor0": colors.0, "inputColor1": colors.1
+            ])?.outputImage?.cropped(to: bounds) ?? output
+        } else if let background = plane.clip.backdrop {
+            let color: CIColor = background == "cream" ? CIColor(red: 1, green: 0.94, blue: 0.79)
+                : background == "blue" ? CIColor(red: 0.28, green: 0.45, blue: 0.74)
+                : background == "pink" ? CIColor(red: 0.94, green: 0.68, blue: 0.74)
+                : background == "black" ? .black : .white
+            output = CIImage(color: color).cropped(to: bounds)
+        }
+        if plane.clip.fadeIn == true {
+            let local = plane.effectLocalTime ?? max(0,time-plane.start)
+            let alpha = min(1,max(0,local/max(0.001,min(0.5,plane.clip.duration))))
+            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: alpha)])
+        }
+        return image.composited(over: output).cropped(to: bounds)
+    }
+
     static func render(scene: FrameInstruction, time: Double, bounds: CGRect,
                        colorOverrides: [UUID: ResolvedPreviewColor] = [:], sourceImage: (FramePlane) -> CIImage?) throws -> CIImage {
         guard let main = scene.planes.first(where: { $0.pip == nil }),
               let mainFrame = sourceImage(main) else {
             throw CompositionError.missingCompositionFrame(time)
         }
-        var output = CIImage(color: .black).cropped(to: bounds)
+        var output = mainImage(mainFrame, plane: main, time: time, bounds: bounds,
+                               colorOverrides: colorOverrides)
+        if let transition = scene.transition, let source = sourceImage(transition.other) {
+            let other = mainImage(source, plane: transition.other, time: time, bounds: bounds,
+                                  colorOverrides: colorOverrides)
+            output = TransitionRenderer.render(transition.kind,
+                from: transition.primaryIsIncoming ? other : output,
+                to: transition.primaryIsIncoming ? output : other,
+                bounds: bounds, progress: transition.progress(at: time))
+        }
+        // PIP/자막/스티커는 전환된 메인 영상 위에 그대로 합성합니다.
         for plane in scene.planes {
-            guard let source = plane.track == main.track ? mainFrame : sourceImage(plane) else { continue }
-            // AVFoundation과 AVAssetImageGenerator는 원본보다 작은 버퍼를 반환할 수 있습니다.
-            // transform을 계산한 트랙의 naturalSize 좌표계로 먼저 맞춥니다.
-            var image = normalize(source, to: plane.sourceSize)
-            let sourceBounds = image.extent
-            if let cube = plane.chromaData {
-                image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
+            guard let pip = plane.pip, let source = sourceImage(plane) else { continue }
+            var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
+                                      colorOverrides: colorOverrides)
+            let box = image.extent
+            let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
+            let pos = MotionPoint.position(pip.motion, at: time - pip.start, fallback: normalized)
+            if let sourceMask = plane.maskImage, box.width > 0, box.height > 0 {
+                let maskBox: CGRect
+                if pip.maskShape == nil && pip.circleMask == true {
+                    let side = min(box.width, box.height)
+                    maskBox = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
+                } else { maskBox = box }
+                let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: maskBox.width / sourceMask.extent.width, y: maskBox.height / sourceMask.extent.height)
+                    .concatenating(CGAffineTransform(translationX: maskBox.minX, y: maskBox.minY)))
+                image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
             }
-            if let override = colorOverrides[plane.clip.id] {
-                image = ColorFilterRenderer.render(override.grade, image: image, bounds: sourceBounds,
-                                                   lut: override.lut, hslData: override.hsl, curveData: override.curve)
-            } else {
-                image = ColorFilterRenderer.render(ClipColorGrade(plane.clip), image: image, bounds: sourceBounds,
-                                                   lut: plane.lut, hslData: plane.hslData, curveData: plane.rgbCurveData)
-            }
-            let localTime = max(0, time - plane.start)
-            for activeEffect in plane.clip.allEffects {
-                let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
-                let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
-                guard localTime >= effectStart, localTime < effectEnd, activeEffect.intensity > 0 else { continue }
-                image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
-                                                  time: localTime - effectStart, duration: effectEnd - effectStart,
-                                                  intensity: activeEffect.intensity, timelineTime: time)
-            }
-            image = image.cropped(to: sourceBounds)
-            let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
-            let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
-            image = image.transformed(by: flipSource.concatenating(plane.transform).concatenating(flipCanvas))
-            if let pip = plane.pip {
-                let box = image.extent
-                let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
-                let pos = MotionPoint.position(pip.motion, at: time - pip.start, fallback: normalized)
-                if let sourceMask = plane.maskImage, box.width > 0, box.height > 0 {
-                    let maskBox: CGRect
-                    if pip.maskShape == nil && pip.circleMask == true {
-                        let side = min(box.width, box.height)
-                        maskBox = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
-                    } else { maskBox = box }
-                    let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: maskBox.width / sourceMask.extent.width, y: maskBox.height / sourceMask.extent.height)
-                        .concatenating(CGAffineTransform(translationX: maskBox.minX, y: maskBox.minY)))
-                    image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
-                }
-                let angle = -pip.rotation(at: time) * .pi / 180
-                let scale = pip.scale(at: time) / pip.safeScale
-                image = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
-                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
-                    .concatenating(CGAffineTransform(rotationAngle: angle))
-                    .concatenating(CGAffineTransform(translationX: pos.x * bounds.width, y: (1-pos.y) * bounds.height)))
-                if pip.opacity(at: time) < 1 {
-                    let alpha = CGFloat(pip.opacity(at: time))
-                    image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
-                }
-            } else if plane.clip.backdrop == "image", let background = plane.backgroundImage, background.extent.width > 0, background.extent.height > 0 {
-                let rect = background.extent
-                let factor = max(bounds.width / rect.width, bounds.height / rect.height)
-                output = background.transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY).scaledThenCentered(factor, bounds)).cropped(to: bounds)
-            } else if plane.clip.backdrop == "blur" {
-                let box = image.extent
-                let factor = max(bounds.width/box.width, bounds.height/box.height)
-                output = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
-                    .scaledThenCentered(factor, bounds)).clampedToExtent().applyingGaussianBlur(sigma: bounds.width/40).cropped(to: bounds)
-            } else if let background = plane.clip.backdrop, background.hasPrefix("gradient_") {
-                let colors: (CIColor, CIColor)
-                switch background {
-                case "gradient_sunset": colors = (CIColor(red: 1, green: 0.48, blue: 0.36), CIColor(red: 0.52, green: 0.26, blue: 0.68))
-                case "gradient_ocean": colors = (CIColor(red: 0.16, green: 0.38, blue: 0.68), CIColor(red: 0.25, green: 0.75, blue: 0.72))
-                case "gradient_mint": colors = (CIColor(red: 0.63, green: 0.87, blue: 0.76), CIColor(red: 0.35, green: 0.59, blue: 0.76))
-                default: colors = (CIColor(red: 0.75, green: 0.68, blue: 0.95), CIColor(red: 0.97, green: 0.77, blue: 0.85))
-                }
-                output = CIFilter(name: "CILinearGradient", parameters: [
-                    "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: bounds.width, y: bounds.height),
-                    "inputColor0": colors.0, "inputColor1": colors.1
-                ])?.outputImage?.cropped(to: bounds) ?? output
-            } else if let background = plane.clip.backdrop {
-                let color: CIColor = background == "cream" ? CIColor(red: 1, green: 0.94, blue: 0.79)
-                    : background == "blue" ? CIColor(red: 0.28, green: 0.45, blue: 0.74)
-                    : background == "pink" ? CIColor(red: 0.94, green: 0.68, blue: 0.74)
-                    : background == "black" ? .black : .white
-                output = CIImage(color: color).cropped(to: bounds)
-            }
-            if plane.pip == nil {
-                let local = max(0, time - plane.start)
-                let remaining = max(0, plane.clip.duration - local)
-                let isIncoming = plane.inDuration > 0 && local < plane.inDuration
-                let isOutgoing = plane.outDuration > 0 && remaining < plane.outDuration
-                let kind = isIncoming ? plane.incomingTransition : (isOutgoing ? plane.outgoingTransition : nil)
-                let progress = isIncoming ? min(1, local / max(0.001, plane.inDuration)) : min(1, remaining / max(0.001, plane.outDuration))
-                if let kind {
-                    switch kind {
-                    case "fade_black", "fade_white":
-                        output = CIImage(color: kind == "fade_white" ? .white : .black).cropped(to: bounds)
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    case "slide_left", "slide_right":
-                        let sign: CGFloat = kind == "slide_left" ? -1 : 1
-                        let direction: CGFloat = isIncoming ? -sign : sign
-                        image = image.transformed(by: CGAffineTransform(translationX: direction * bounds.width * (1 - progress), y: 0))
-                    case "slide_up", "slide_down":
-                        let sign: CGFloat = kind == "slide_up" ? 1 : -1
-                        let direction: CGFloat = isIncoming ? -sign : sign
-                        image = image.transformed(by: CGAffineTransform(translationX: 0, y: direction * bounds.height * (1 - progress)))
-                    case "blur":
-                        image = image.clampedToExtent().applyingGaussianBlur(sigma: bounds.width * 0.035 * (1 - progress)).cropped(to: bounds)
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    case "spin":
-                        let angle = (isIncoming ? -1.0 : 1.0) * (1 - progress) * Double.pi / 2
-                        image = image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY).rotated(by: angle).translatedBy(x: bounds.midX, y: bounds.midY))
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    case "wipe":
-                        let visibleWidth = bounds.width * progress
-                        let x = isIncoming ? bounds.minX : bounds.maxX - visibleWidth
-                        image = image.cropped(to: CGRect(x: x, y: bounds.minY, width: visibleWidth, height: bounds.height))
-                    case "zoom":
-                        let zoom = isIncoming ? 0.65 + 0.35 * progress : 1 + 0.35 * (1 - progress)
-                        image = image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: bounds.midX, y: bounds.midY))
-                        image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: progress)])
-                    default: break
-                    }
-                }
-            }
-            if plane.clip.fadeIn == true && plane.pip == nil {
-                let alpha = min(1,max(0,(time-plane.start)/min(0.5,plane.clip.duration)))
-                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: alpha)])
+            let angle = -pip.rotation(at: time) * .pi / 180
+            let scale = pip.scale(at: time) / pip.safeScale
+            image = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
+                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
+                .concatenating(CGAffineTransform(rotationAngle: angle))
+                .concatenating(CGAffineTransform(translationX: pos.x * bounds.width, y: (1-pos.y) * bounds.height)))
+            if pip.opacity(at: time) < 1 {
+                let alpha = CGFloat(pip.opacity(at: time))
+                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
             }
             let blendFilters = ["multiply": "CIMultiplyBlendMode", "screen": "CIScreenBlendMode",
                                 "overlay": "CIOverlayBlendMode", "softLight": "CISoftLightBlendMode",
@@ -1301,12 +1526,12 @@ actor EditorPausedFrameRenderer {
             CMTimeRangeContainsTime($0.timeRange, time: target)
         }) else { throw CompositionError.missingCompositionFrame(time) }
         var sources: [CMPersistentTrackID: CGImage] = [:]
-        for plane in scene.planes {
+        for plane in scene.allPlanes {
             try Task.checkCancellation()
             let elapsed = max(0, target.seconds - plane.start)
-            let speed = min(2, max(0.25, plane.clip.speed))
+            let speed = plane.sourcePlaybackRate ?? min(2, max(0.25, plane.clip.speed))
             let duration = plane.sourceRange.duration.seconds
-            let sourceSeconds = plane.sourceRange.start.seconds + min(max(0, duration - 1.0 / 600), elapsed * speed)
+            let sourceSeconds = plane.sourceRange.start.seconds + (plane.effectLocalTime != nil ? 0 : min(max(0, duration - 1.0 / 600), elapsed * speed))
             let sourceTime = CMTime(seconds: sourceSeconds, preferredTimescale: 600)
             let key = "\(plane.sourceURL.path)|\(sourceTime.value)" as NSString
             let frame: CGImage
@@ -1326,7 +1551,7 @@ actor EditorPausedFrameRenderer {
         try Task.checkCancellation()
         let bounds = CGRect(origin: .zero, size: videoComposition.renderSize)
         var resolved: [UUID: ResolvedPreviewColor] = [:]
-        for plane in scene.planes {
+        for plane in scene.allPlanes {
             if let override = colorOverrides[plane.clip.id] { resolved[plane.clip.id] = try ResolvedPreviewColor(override) }
         }
         let result = try FrameRenderPipeline.render(scene: scene, time: target.seconds, bounds: bounds, colorOverrides: resolved) { plane in
diff --git a/ios/VideoEditApp/Media/VideoEffectSampleCache.swift b/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
index eb307a3a0489585008b7bd406bf12eca828d6905..dc3adf76e101c453d52aff83a6e8457718f44365 100644
--- a/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
+++ b/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
@@ -139,3 +139,78 @@ actor VideoEffectSampleCache {
         return preview
     }
 }
+
+// 두 개의 자체 제작 영상으로 모든 전환을 같은 렌더러에서 미리 봅니다.
+actor TransitionSampleCache {
+    static let shared = TransitionSampleCache()
+    static let secondSampleURL = Bundle.main.url(forResource: "TransitionSampleB", withExtension: "mp4")
+    private let context = CIContext(options: [.cacheIntermediates: false])
+    private final class Box {
+        let preview: VideoEffectSampleCache.Preview
+        init(_ preview: VideoEffectSampleCache.Preview) { self.preview = preview }
+    }
+    private let cache = NSCache<NSString, Box>()
+    private var framesTask: Task<([CGImage],[CGImage]),Error>?
+    private enum SampleError: Error { case missingVideo, missingFrame }
+
+    init() {
+        cache.totalCostLimit = 28 * 1024 * 1024
+        cache.countLimit = 35
+    }
+
+    private func originals() async throws -> ([CGImage],[CGImage]) {
+        if let framesTask { return try await framesTask.value }
+        let task = Task.detached(priority: .utility) { () async throws -> ([CGImage],[CGImage]) in
+            guard let a = VideoEffectSampleCache.sampleURL, let b = Self.secondSampleURL else { throw SampleError.missingVideo }
+            func decode(_ url: URL) async throws -> [CGImage] {
+                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
+                generator.appliesPreferredTrackTransform = true
+                generator.maximumSize = CGSize(width: 192, height: 108)
+                generator.requestedTimeToleranceBefore = CMTime(value: 1,timescale: 24)
+                generator.requestedTimeToleranceAfter = CMTime(value: 1,timescale: 24)
+                var frames: [CGImage] = []
+                for i in 0..<24 {
+                    try Task.checkCancellation()
+                    let (image,_) = try await generator.image(at: CMTime(value: Int64(i*2),timescale:24))
+                    frames.append(image)
+                }
+                return frames
+            }
+            return (try await decode(a), try await decode(b))
+        }
+        framesTask = task
+        do { return try await task.value }
+        catch { framesTask = nil; throw error }
+    }
+
+    func preview(kind: String, animated: Bool) async throws -> VideoEffectSampleCache.Preview {
+        let key = "\(kind)|\(animated)" as NSString
+        if let hit = cache.object(forKey: key) { return hit.preview }
+        let (first,second) = try await originals()
+        try Task.checkCancellation()
+        if let hit = cache.object(forKey: key) { return hit.preview }
+        let bounds = CGRect(x: 0,y: 0,width: 192,height: 108)
+        func normalized(_ frame: CGImage) -> CIImage {
+            let source = CIImage(cgImage: frame)
+            return source.transformed(by: CGAffineTransform(scaleX: bounds.width/source.extent.width,
+                                                           y: bounds.height/source.extent.height)).cropped(to: bounds)
+        }
+        var images: [CGImage] = []
+        for i in animated ? Array(0..<24) : [11] {
+            try Task.checkCancellation()
+            let progress = min(1,max(0,(Double(i)-4)/15))
+            let result = try autoreleasepool {
+                let a = normalized(first[i]), b = normalized(second[i])
+                let rendered = TransitionRenderer.render(kind, from: a, to: b, bounds: bounds, progress: progress)
+                guard let frame = context.createCGImage(rendered, from: bounds) else { throw SampleError.missingFrame }
+                return frame
+            }
+            images.append(result)
+            await Task.yield()
+        }
+        try Task.checkCancellation()
+        let result = VideoEffectSampleCache.Preview(frames: images, interval: 1/12)
+        cache.setObject(Box(result), forKey: key, cost: images.reduce(0) { $0+$1.bytesPerRow*$1.height })
+        return result
+    }
+}
diff --git a/ios/VideoEditApp/Models/Project.swift b/ios/VideoEditApp/Models/Project.swift
index 9b4758c86cdac3fbb28dc56384927b0d5c8a97af..b942704b8d5160229efab5fe0debec534f19e8aa 100644
--- a/ios/VideoEditApp/Models/Project.swift
+++ b/ios/VideoEditApp/Models/Project.swift
@@ -13,6 +13,166 @@ enum CanvasAspectRatio {
     }
 }
 
+// 전환 ID는 프로젝트에 저장되므로 기존 10개 ID를 그대로 유지합니다.
+enum TransitionCatalog {
+    struct Entry: Identifiable, Equatable {
+        let id: String
+        let title: String
+        let detail: String
+        let category: String
+        let icon: String
+        init(_ id: String, _ title: String, _ detail: String, _ category: String, _ icon: String) {
+            self.id = id; self.title = title; self.detail = detail; self.category = category; self.icon = icon
+        }
+    }
+
+    static let entries: [Entry] = [
+        .init("dissolve","디졸브","두 화면이 부드럽게 겹쳐요","기본","circle.lefthalf.filled"),
+        .init("fade_black","페이드 블랙","검정 화면을 거쳐 전환","기본","circle.fill"),
+        .init("fade_white","페이드 화이트","흰 화면을 거쳐 전환","기본","circle"),
+        .init("fade_gray","페이드 그레이","회색 화면을 거쳐 전환","기본","circle.lefthalf.filled"),
+        .init("flash","화이트 플래시","짧고 강한 빛으로 연결","기본","bolt.fill"),
+        .init("soft_flash","소프트 플래시","부드러운 빛과 디졸브","기본","sun.max"),
+        .init("slide_left","왼쪽 슬라이드","두 장면이 왼쪽으로 이동","이동","arrow.left"),
+        .init("slide_right","오른쪽 슬라이드","두 장면이 오른쪽으로 이동","이동","arrow.right"),
+        .init("slide_up","위 슬라이드","두 장면이 위쪽으로 이동","이동","arrow.up"),
+        .init("slide_down","아래 슬라이드","두 장면이 아래쪽으로 이동","이동","arrow.down"),
+        .init("slide_diagonal","대각선 슬라이드","대각선으로 밀어서 연결","이동","arrow.up.left"),
+        .init("cover_left","왼쪽 덮기","새 화면이 오른쪽에서 덮어요","이동","arrow.left.to.line"),
+        .init("cover_right","오른쪽 덮기","새 화면이 왼쪽에서 덮어요","이동","arrow.right.to.line"),
+        .init("cover_up","위 덮기","새 화면이 아래에서 덮어요","이동","arrow.up.to.line"),
+        .init("cover_down","아래 덮기","새 화면이 위에서 덮어요","이동","arrow.down.to.line"),
+        .init("reveal_left","왼쪽 걷어내기","앞 화면이 왼쪽으로 사라져요","이동","arrow.left"),
+        .init("reveal_right","오른쪽 걷어내기","앞 화면이 오른쪽으로 사라져요","이동","arrow.right"),
+        .init("reveal_up","위 걷어내기","앞 화면이 위로 사라져요","이동","arrow.up"),
+        .init("reveal_down","아래 걷어내기","앞 화면이 아래로 사라져요","이동","arrow.down"),
+        .init("wipe","왼쪽 와이프","왼쪽에서 오른쪽으로 교체","와이프","rectangle.lefthalf.inset.filled"),
+        .init("wipe_right","오른쪽 와이프","오른쪽에서 왼쪽으로 교체","와이프","rectangle.righthalf.inset.filled"),
+        .init("wipe_up","위 와이프","아래에서 위로 교체","와이프","rectangle.topthird.inset.filled"),
+        .init("wipe_down","아래 와이프","위에서 아래로 교체","와이프","rectangle.bottomthird.inset.filled"),
+        .init("wipe_soft","소프트 와이프","부드러운 경계로 교체","와이프","drop.halffull"),
+        .init("wipe_diagonal","대각선 와이프","대각선 경계가 이동","와이프","line.diagonal"),
+        .init("split_horizontal","가로 열기","중앙에서 좌우로 열려요","와이프","rectangle.split.2x1"),
+        .init("split_vertical","세로 열기","중앙에서 상하로 열려요","와이프","rectangle.split.1x2"),
+        .init("blinds_vertical","세로 블라인드","여러 세로 조각으로 교체","와이프","rectangle.split.3x1"),
+        .init("blinds_horizontal","가로 블라인드","여러 가로 조각으로 교체","와이프","rectangle.split.1x2"),
+        .init("checker","체크보드","격자 모양으로 화면 교체","와이프","square.grid.3x3"),
+        .init("iris_open","아이리스 오픈","원이 커지면서 장면 교체","모양","circle.dotted"),
+        .init("iris_close","아이리스 클로즈","원이 닫히며 장면 교체","모양","circle.inset.filled"),
+        .init("diamond","다이아몬드","마름모가 커지며 장면 교체","모양","diamond"),
+        .init("box_open","사각형 열기","중앙 사각형이 확대돼요","모양","square.dashed"),
+        .init("zoom","줌 인","새 화면을 확대하며 연결","줌·회전","arrow.up.left.and.arrow.down.right"),
+        .init("zoom_out","줌 아웃","새 화면을 축소하며 연결","줌·회전","arrow.down.right.and.arrow.up.left"),
+        .init("zoom_cross","줌 크로스","두 화면의 크기가 교차","줌·회전","plus.magnifyingglass"),
+        .init("spin","시계 회전","시계 방향으로 돌며 전환","줌·회전","arrow.clockwise"),
+        .init("spin_reverse","반시계 회전","반대 방향으로 돌며 전환","줌·회전","arrow.counterclockwise"),
+        .init("spin_zoom","회전 줌","확대와 회전이 함께 적용","줌·회전","arrow.triangle.2.circlepath"),
+        .init("blur","블러 디졸브","흐려졌다 선명해져요","효과","drop"),
+        .init("motion_blur_x","가로 모션 블러","가로 방향 속도감","효과","wind"),
+        .init("motion_blur_y","세로 모션 블러","세로 방향 속도감","효과","wind"),
+        .init("pixel","픽셀 전환","픽셀 블록이 커졌다 작아져요","효과","square.grid.3x3"),
+        .init("glitch","글리치","색 채널과 화면이 흔들려요","효과","waveform.path"),
+        .init("shake","셰이크","짧은 흔들림으로 연결","효과","camera.metering.unknown"),
+        .init("ripple","물결","중앙부터 물결 왜곡","효과","water.waves"),
+        .init("film_burn","필름 번","따뜻한 필름 빛과 전환","효과","flame")
+    ]
+    static let categories = ["인기","전체","기본","이동","와이프","모양","줌·회전","효과","즐겨찾기"]
+    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
+    static let popular = ["dissolve","fade_black","slide_left","wipe_soft","zoom","blur","flash","iris_open","glitch","spin"]
+    static func filtered(category: String, search: String, favorites: Set<String>) -> [Entry] {
+        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
+        if !query.isEmpty {
+            return entries.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query) }
+        }
+        if category == "인기" { return popular.compactMap { byID[$0] } }
+        if category == "전체" { return entries }
+        if category == "즐겨찾기" { return entries.filter { favorites.contains($0.id) } }
+        return entries.filter { $0.category == category }
+    }
+}
+
+// 전환은 경계 전후의 영상 구간만 사용하며 프로젝트 길이와 오디오를 변경하지 않습니다.
+struct TransitionTiming: Equatable {
+    let kind: String
+    var before: Double
+    var after: Double
+    var duration: Double { before + after }
+
+    static func safe(_ value: Double, maximum: Double) -> Double {
+        guard value.isFinite, maximum.isFinite else { return 0 }
+        return max(0, min(maximum, value))
+    }
+
+    static func raw(left: EditClip, right: EditClip) -> TransitionTiming? {
+        guard left.transitionTarget == right.id, let kind = left.transitionOut, TransitionCatalog.byID[kind] != nil else { return nil }
+        let fallback = safe(left.transitionDuration ?? 0.6, maximum: min(left.duration,right.duration)) / 2
+        return TransitionTiming(kind: kind,
+            before: safe(left.transitionBefore ?? fallback, maximum: left.duration),
+            after: safe(left.transitionAfter ?? fallback, maximum: right.duration))
+    }
+
+    // 한 클립의 시작/끝 전환이 겹치면 비례 축소하여 항상 한 경계만 활성화됩니다.
+    static func resolved(_ clips: [EditClip]) -> [TransitionTiming?] {
+        guard clips.count > 1 else { return [] }
+        var result = (0..<(clips.count-1)).map { raw(left: clips[$0], right: clips[$0+1]) }
+        for index in clips.indices {
+            let incoming = index > 0 ? result[index-1]?.after ?? 0 : 0
+            let outgoing = index < result.count ? result[index]?.before ?? 0 : 0
+            let total = incoming + outgoing
+            if total > clips[index].duration, total > 0 {
+                let scale = max(0,clips[index].duration) / total
+                if index > 0 { result[index-1]?.after = incoming * scale }
+                if index < result.count { result[index]?.before = outgoing * scale }
+            }
+        }
+        return result
+    }
+}
+
+struct TransitionEditDraft: Equatable {
+    let leftID: UUID
+    let rightID: UUID
+    var kind: String?
+    var before: Double
+    var after: Double
+    var allBoundaries = false
+    private let initialKind: String?
+    private let initialBefore: Double
+    private let initialAfter: Double
+
+    init(left: EditClip, right: EditClip, existing: TransitionTiming?) {
+        leftID = left.id; rightID = right.id; kind = existing?.kind
+        before = existing?.before ?? min(0.3,left.duration)
+        after = existing?.after ?? min(0.3,right.duration)
+        initialKind = kind; initialBefore = before; initialAfter = after
+    }
+
+    func index(in clips: [EditClip]) -> Int? {
+        guard let i = clips.firstIndex(where: { $0.id == leftID }), i+1 < clips.count, clips[i+1].id == rightID else { return nil }
+        return i
+    }
+
+    func applying(to clips: [EditClip]) -> [EditClip] {
+        guard let selected = index(in: clips) else { return clips }
+        if !allBoundaries, kind == initialKind, before == initialBefore, after == initialAfter { return clips }
+        var edited = clips
+        for i in 0..<(clips.count-1) where i == selected || allBoundaries {
+            if let kind, TransitionCatalog.byID[kind] != nil {
+                let a = TransitionTiming.safe(before, maximum: clips[i].duration)
+                let b = TransitionTiming.safe(after, maximum: clips[i+1].duration)
+                if a+b > 0.001 {
+                    edited[i].transitionOut = kind; edited[i].transitionTarget = clips[i+1].id
+                    edited[i].transitionBefore = a; edited[i].transitionAfter = b; edited[i].transitionDuration = a+b
+                    continue
+                }
+            }
+            edited[i].transitionOut = nil; edited[i].transitionTarget = nil
+            edited[i].transitionBefore = nil; edited[i].transitionAfter = nil; edited[i].transitionDuration = nil
+        }
+        return edited
+    }
+}
+
 struct SubtitleCue: Equatable {
     var start: Double
     var end: Double
diff --git a/ios/VideoEditApp/TransitionSampleB.mp4 b/ios/VideoEditApp/TransitionSampleB.mp4
new file mode 100644
index 0000000000000000000000000000000000000000..0096ef98feb4b4b5f83ca61673d6f80e7e48f531
GIT binary patch
literal 20355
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
U=l#Gh1gdowbb=d#Ue*-up?bZ?O#lD@

literal 0
HcmV?d00001

diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index b418fa2e493f6559a26741e5420ae5276af0c261..9ed33ff35dc2692269abc589109d77a9264dd4c5 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -585,11 +585,6 @@ private struct TimelineAudioMedia {
     let cue: AudioCue?
 }
 
-private struct TransitionBoundary: Identifiable {
-    let id: UUID
-    let nextID: UUID
-}
-
 // 세로 정렬 드래그는 시간 이동 드래그와 별개의 상태입니다.
 private struct TrackRowDrag {
     let id: TrackKind
@@ -1087,6 +1082,76 @@ private struct AudioSpeedSettings: View {
 }
 
 // 화면에서 실제로 보이는 셀만 샘플 렌더링 및 반복 재생을 요청합니다.
+private struct TransitionSampleThumbnail: View {
+    static let viewport = "transitionSampleViewport"
+    let entry: TransitionCatalog.Entry
+    let viewportHeight: CGFloat
+    let autoplay: Bool
+    @Environment(\.accessibilityReduceMotion) private var reduceMotion
+    @State private var visible = false
+    @State private var poster: CGImage?
+    @State private var loop: VideoEffectSampleCache.Preview?
+    @State private var failed = false
+
+    private var mode: Int { visible ? (autoplay && !reduceMotion ? 2 : 1) : 0 }
+    var body: some View {
+        ZStack {
+            AppTheme.surface
+            if mode == 2, let loop {
+                TimelineView(.animation(minimumInterval: loop.interval, paused: !visible)) { tick in
+                    if let frame = loop.frame(at: tick.date) { sample(frame) }
+                }
+            } else if let poster { sample(poster) }
+            else {
+                VStack(spacing: 4) {
+                    Image(systemName: entry.icon).font(.system(size: 20, weight: .medium))
+                    Text(failed ? "샘플 없음" : "준비 중").font(.system(size: 9))
+                }.foregroundStyle(AppTheme.secondaryText)
+            }
+        }.frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 8))
+            .overlay(alignment: .bottomTrailing) {
+                Image(systemName: mode == 2 && loop != nil ? "repeat" : "play.fill")
+                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
+                    .padding(5).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5)).padding(3)
+            }
+            .background {
+                GeometryReader { geo in
+                    let frame = geo.frame(in: .named(Self.viewport))
+                    Color.clear.onAppear { update(frame) }
+                        .onChange(of: frame) { _, rect in update(rect) }
+                        .onChange(of: viewportHeight) { _, _ in update(frame) }
+                }
+            }
+            .task(id: mode) {
+                let request = mode
+                guard request > 0 else { return }
+                failed = false
+                do {
+                    let still = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: false)
+                    try Task.checkCancellation()
+                    poster = still.frames.first
+                    if request == 2 {
+                        let frames = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: true)
+                        try Task.checkCancellation(); loop = frames
+                    }
+                } catch { if !Task.isCancelled { failed = true } }
+            }
+            .onChange(of: mode) { _, request in if request != 2 { loop = nil } }
+            .onDisappear { visible = false; poster = nil; loop = nil }
+            .accessibilityHidden(true)
+    }
+
+    private func update(_ frame: CGRect) {
+        let overlap = min(frame.maxY,viewportHeight) - max(frame.minY,0)
+        visible = viewportHeight > 0 && overlap > 8
+        if !visible { poster = nil; loop = nil }
+    }
+    private func sample(_ frame: CGImage) -> some View {
+        Image(decorative: frame, scale: 1, orientation: .up).resizable().scaledToFill()
+            .frame(width: 112,height: 63).clipped()
+    }
+}
+
 private struct EffectSampleThumbnail: View {
     static let viewport = "videoEffectSampleViewport"
     let entry: VideoEffectCatalog.Entry
@@ -1375,7 +1440,20 @@ struct EditorView: View {
     @State private var subtitleDocument = SubtitleDocument(text: "")
     @Environment(\.scenePhase) private var scenePhase
     @State private var playhead: Double = 0
-    @State private var transitionBoundary: TransitionBoundary?
+    @State private var transitionDraft: TransitionEditDraft?
+    @State private var transitionTab = "전환"
+    @State private var transitionCategory = "인기"
+    @State private var transitionSearchVisible = false
+    @State private var transitionSearch = ""
+    @FocusState private var transitionSearchFocused: Bool
+    @State private var transitionReturnPosition: (time: Double, offset: Double)?
+    @State private var transitionRefreshTask: Task<Void, Never>?
+    @State private var transitionPlaybackRange: ClosedRange<Double>?
+    @AppStorage("transitionFavorites") private var transitionFavoriteIDs = ""
+    @AppStorage("transitionSampleAutoplay") private var transitionSampleAutoplay = true
+    @AppStorage("transitionPortraitFraction") private var transitionPortraitFraction = 0.65
+    @AppStorage("transitionLandscapeFraction") private var transitionLandscapeFraction = 0.65
+    @GestureState private var transitionResizeTranslation: CGFloat = 0
     @State private var selectedClipID: UUID?
     @State private var previewTask: Task<Void, Never>?
     @State private var previewLoading = false
@@ -1582,6 +1660,11 @@ struct EditorView: View {
             guard let item = notification.object as? AVPlayerItem, item === player.currentItem,
                   wantsPlayback, !isSeeking, !previewLoading,
                   player.currentTime().seconds >= project.duration - 0.08 else { return }
+            if let range = transitionPlaybackRange {
+                playhead = range.lowerBound
+                seekPreview(playAfter: true)
+                return
+            }
             pausePlayback()
             playhead = project.duration
             schedulePreviewStill(item: item, logicalTime: playhead)
@@ -1629,6 +1712,7 @@ struct EditorView: View {
             // 전체화면 미리보기 전환 중에는 플레이어를 유지합니다.
             guard !showFullPreview else { return }
             effectRefreshTask?.cancel()
+            transitionRefreshTask?.cancel(); transitionRefreshTask = nil
             cancelColorFastPreview(); colorSourceTask?.cancel(); colorReferenceTask?.cancel()
             cancelPreviewStill(clear: true)
             finishRecording(); previewTask?.cancel(); trimPreviewTask?.cancel(); trimPreviewGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator?.cancelAllCGImageGeneration(); pausePlayback()
@@ -1821,7 +1905,6 @@ struct EditorView: View {
         .fileImporter(isPresented: $showMusicPicker,
                       allowedContentTypes: audioImportContentTypes,
                       onCompletion: handleAudioImport)
-        .sheet(item: $transitionBoundary) { boundary in transitionPicker(boundary) }
         .sheet(isPresented: $showSubtitleTranslation) {
             if #available(iOS 18.0, *) {
                 SubtitleTranslationView(items: project.canvasOverlays.filter { $0.hidden != true && $0.locked != true && !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { original, translated, keepOriginal in
@@ -1856,7 +1939,9 @@ struct EditorView: View {
     private var editorScreen: some View {
         GeometryReader { geometry in
             Group {
-                if canvasMode {
+                if transitionDraft != nil {
+                    AnyView(transitionEditorLayout(size: geometry.size))
+                } else if canvasMode {
                     if geometry.size.width > geometry.size.height {
                         HStack(spacing: 0) { VStack { AnyView(canvasPreview).frame(width: editingPreviewSize.width > 0 ? min(editingPreviewSize.width, geometry.size.width * 0.57) : geometry.size.width * 0.52, height: editingPreviewSize.height > 0 ? min(editingPreviewSize.height, max(60, geometry.size.height - 64)) : nil); playbackBar }; Spacer(minLength: 0); AnyView(canvasPanel).frame(width: geometry.size.width * 0.43) }
                     } else {
@@ -2200,7 +2285,7 @@ struct EditorView: View {
                 }.frame(width: width, height: height)
                     .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
             }
-        }.allowsHitTesting(!showFullPreview && trimDragClipID == nil && !audioMode && effectDraft == nil && colorDraft == nil &&
+        }.allowsHitTesting(!showFullPreview && trimDragClipID == nil && !audioMode && transitionDraft == nil && effectDraft == nil && colorDraft == nil &&
                            !(activeTool == "오디오" && selectedAudioCue != nil && audioTimelineTool != nil))
         .onChange(of: overlayMoveGestureActive) { _, active in
             guard !active else { return }
@@ -2568,9 +2653,9 @@ struct EditorView: View {
                                 let boundary = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
                                 let target = project.clips[index + 1]
                                 Button {
-                                    pausePlayback(); transitionBoundary = TransitionBoundary(id: clip.id, nextID: target.id)
+                                    beginTransitionEditor(leftID: clip.id, rightID: target.id)
                                 } label: {
-                                    Image(systemName: "arrow.left.arrow.right")
+                                    Image(systemName: clip.transitionTarget == target.id ? (TransitionCatalog.byID[clip.transitionOut ?? ""]?.icon ?? "arrow.left.arrow.right") : "arrow.left.arrow.right")
                                         .font(.system(size: 11, weight: .bold))
                                         .foregroundStyle(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accentForeground : AppTheme.primaryText).frame(width: 32, height: 32)
                                         .background(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accent : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
@@ -3747,73 +3832,482 @@ struct EditorView: View {
             }
     }
 
-    private func transitionPicker(_ boundary: TransitionBoundary) -> some View {
-        NavigationStack {
-            ScrollView {
-            VStack(alignment: .leading, spacing: 16) {
-                Text("화면 전환").font(.title2.bold())
-                if let index = project.clips.firstIndex(where: { $0.id == boundary.id }), index + 1 < project.clips.count, project.clips[index + 1].id == boundary.nextID {
-                    Text("클립 \(index + 1) → 클립 \(index + 2)").font(.subheadline).foregroundStyle(AppTheme.secondaryText)
-                    let clip = project.clips[index]
-                    let next = project.clips[index + 1]
-                    let selected = clip.transitionTarget == next.id ? clip.transitionOut : nil
-                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
-                        ForEach(["없음", "페이드 블랙", "페이드 화이트", "왼쪽 슬라이드", "오른쪽 슬라이드", "위 슬라이드", "아래 슬라이드", "줌", "블러", "회전", "와이프"], id: \.self) { title in
-                            let value = ["페이드 블랙":"fade_black", "페이드 화이트":"fade_white", "왼쪽 슬라이드":"slide_left", "오른쪽 슬라이드":"slide_right", "위 슬라이드":"slide_up", "아래 슬라이드":"slide_down", "줌":"zoom", "블러":"blur", "회전":"spin", "와이프":"wipe"][title]
-                            Button {
-                                pushUndo(); project.clips[index].transitionOut = value
-                                project.clips[index].transitionTarget = value == nil ? nil : next.id
-                                project.clips[index].transitionDuration = value == nil ? nil : (clip.transitionDuration ?? 0.6)
-                                if value == nil {
-                                    project.clips[index].transitionBefore = nil
-                                    project.clips[index].transitionAfter = nil
-                                }
-                                persist(); refreshPreview()
-                            } label: {
-                                VStack(spacing: 8) {
-                                    Image(systemName: ["없음":"circle.slash", "페이드 블랙":"circle.lefthalf.filled", "페이드 화이트":"circle.righthalf.filled", "왼쪽 슬라이드":"arrow.left", "오른쪽 슬라이드":"arrow.right", "위 슬라이드":"arrow.up", "아래 슬라이드":"arrow.down", "줌":"arrow.up.left.and.arrow.down.right", "블러":"drop.halffull", "회전":"arrow.triangle.2.circlepath", "와이프":"rectangle.lefthalf.inset.filled"][title] ?? "circle").font(.title2)
-                                    Text(title).font(.caption)
-                                }.frame(maxWidth: .infinity, minHeight: 76)
-                                    .background(selected == value ? AppTheme.accent.opacity(0.25) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
-                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == value ? AppTheme.accent : .clear, lineWidth: 2))
+    // MARK: - 화면 전환 스튜디오
+
+    private var transitionIndex: Int? { transitionDraft?.index(in: project.clips) }
+    private var transitionSelectedTiming: TransitionTiming? {
+        guard let draft = transitionDraft, let index = transitionIndex else { return nil }
+        return TransitionTiming.resolved(draft.applying(to: project.clips))[index]
+    }
+    private var transitionCut: Double {
+        guard let index = transitionIndex else { return 0 }
+        return project.clips.prefix(index+1).reduce(0) { $0+$1.duration }
+    }
+    private var transitionLimits: (before: Double, after: Double) {
+        guard let index = transitionIndex else { return (0,0) }
+        let left = project.clips[index], right = project.clips[index+1]
+        if transitionDraft?.allBoundaries == true { return (left.duration,right.duration) }
+        let timings = TransitionTiming.resolved(project.clips)
+        let previous = index > 0 ? timings[index-1]?.after ?? 0 : 0
+        let next = index+1 < timings.count ? timings[index+1]?.before ?? 0 : 0
+        return (max(0,left.duration-previous),max(0,right.duration-next))
+    }
+    private var transitionReplayRange: ClosedRange<Double> {
+        guard let index = transitionIndex else { return 0...max(0.001,project.duration) }
+        let cut = transitionCut
+        let timing = transitionSelectedTiming
+        let lower = max(cut-project.clips[index].duration, cut-(timing?.before ?? 0)-0.35)
+        let upper = min(cut+project.clips[index+1].duration, cut+(timing?.after ?? 0)+0.35)
+        return lower...max(lower+0.001, upper)
+    }
+
+    private func beginTransitionEditor(leftID: UUID, rightID: UUID) {
+        guard transitionDraft == nil, !canvasMode, !overlayDraftMode, !audioMode, !audioBusy,
+              effectDraft == nil, colorDraft == nil, !importing,
+              let index = project.clips.firstIndex(where: { $0.id == leftID }),
+              index+1 < project.clips.count, project.clips[index+1].id == rightID else { return }
+        pausePlayback()
+        transitionReturnPosition = (playhead,timelineViewportOffset)
+        let existing = TransitionTiming.resolved(project.clips)[index]
+        transitionDraft = TransitionEditDraft(left: project.clips[index], right: project.clips[index+1], existing: existing)
+        transitionTab = "전환"; transitionCategory = existing.flatMap { TransitionCatalog.byID[$0.kind]?.category } ?? "인기"
+        resetTransitionSearch()
+        showTransitionFrame()
+        refreshPreview()
+    }
+
+    private func finishTransitionEditor(save: Bool) {
+        guard let draft = transitionDraft else { return }
+        if save {
+            guard draft.index(in: project.clips) != nil else { return }
+            let updated = draft.applying(to: project.clips)
+            if updated != project.clips { pushUndo(); project.clips = updated; persist() }
+        }
+        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
+        pausePlayback(); transitionDraft = nil; resetTransitionSearch()
+        if let position = transitionReturnPosition {
+            playhead = min(project.duration,max(0,position.time)); timelineViewportOffset = position.offset
+        }
+        transitionReturnPosition = nil
+        refreshPreview()
+    }
+
+    private func showTransitionFrame() {
+        let timing = transitionSelectedTiming
+        let cut = transitionCut
+        // 검정/흰색 페이드의 정확한 중앙만 멈춰 보이지 않도록 전환이 진행 중인 시점으로 이동합니다.
+        if let timing, timing.before > 0.001 { playhead = max(0,cut-timing.before*0.45) }
+        else if let timing, timing.after > 0.001 { playhead = min(project.duration,cut+timing.after*0.45) }
+        else { playhead = min(project.duration,max(0,cut-0.04)) }
+    }
+
+    private func scheduleTransitionPreview(immediate: Bool = false) {
+        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
+        pausePlayback()
+        showTransitionFrame()
+        if immediate { refreshPreview(); return }
+        transitionRefreshTask = Task { @MainActor in
+            try? await Task.sleep(for: .milliseconds(180))
+            guard !Task.isCancelled, transitionDraft != nil else { return }
+            transitionRefreshTask = nil
+            refreshPreview()
+        }
+    }
+
+    private func chooseTransition(_ kind: String?) {
+        guard var draft = transitionDraft else { return }
+        transitionSearchFocused = false
+        draft.kind = kind
+        if kind != nil {
+            let limits = transitionLimits
+            draft.before = min(limits.before, max(0,draft.before))
+            draft.after = min(limits.after, max(0,draft.after))
+            if draft.before+draft.after <= 0.001 {
+                draft.before = min(0.3,limits.before); draft.after = min(0.3,limits.after)
+            }
+        }
+        transitionDraft = draft; scheduleTransitionPreview(immediate: true)
+        UISelectionFeedbackGenerator().selectionChanged()
+    }
+
+    private func setTransitionTime(before: Double? = nil, after: Double? = nil, immediate: Bool = false) {
+        guard var draft = transitionDraft, draft.kind != nil else { return }
+        let limits = transitionLimits
+        if let before { draft.before = TransitionTiming.safe(before, maximum: limits.before) }
+        if let after { draft.after = TransitionTiming.safe(after, maximum: limits.after) }
+        transitionDraft = draft; scheduleTransitionPreview(immediate: immediate)
+    }
+
+    private func setTransitionTotal(_ seconds: Double, immediate: Bool = false) {
+        let limits = transitionLimits
+        let target = min(limits.before+limits.after,max(0,seconds))
+        var before = min(limits.before,target/2), after = min(limits.after,target/2)
+        before += min(limits.before-before,max(0,target-before-after))
+        after += min(limits.after-after,max(0,target-before-after))
+        setTransitionTime(before: before, after: after, immediate: immediate)
+    }
+
+    private func toggleTransitionScope() {
+        guard var draft = transitionDraft else { return }
+        draft.allBoundaries.toggle(); transitionDraft = draft
+        let limits = transitionLimits
+        draft.before = min(limits.before,draft.before); draft.after = min(limits.after,draft.after)
+        transitionDraft = draft; scheduleTransitionPreview(immediate: true)
+    }
+
+    private func playTransitionPreview() {
+        if wantsPlayback { pausePlayback(); return }
+        guard transitionDraft != nil, !previewLoading, previewError == nil, transitionRefreshTask == nil,
+              player.currentItem != nil else { return }
+        let range = transitionReplayRange
+        playhead = range.lowerBound
+        transitionPlaybackRange = range
+        wantsPlayback = true
+        seekPreview(playAfter: true)
+    }
+
+    private func transitionPanelFraction(landscape: Bool, available: CGFloat) -> CGFloat {
+        let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
+        return StickerPanelLayout.fraction(stored.isFinite ? stored : 0.65, available: available,
+                                          landscape: landscape, translation: transitionResizeTranslation)
+    }
+    private func saveTransitionFraction(_ fraction: CGFloat, landscape: Bool) {
+        if landscape { transitionLandscapeFraction = Double(fraction) }
+        else { transitionPortraitFraction = Double(fraction) }
+    }
+    private func transitionResizeHandle(landscape: Bool, available: CGFloat) -> some View {
+        Capsule().fill(AppTheme.secondaryText.opacity(0.8))
+            .frame(width: landscape ? 4 : 36,height: landscape ? 36 : 4)
+            .frame(maxWidth: landscape ? 24 : .infinity,maxHeight: landscape ? .infinity : 24)
+            .background(AppTheme.surface).contentShape(Rectangle())
+            .gesture(DragGesture(minimumDistance: 3,coordinateSpace: .global)
+                .updating($transitionResizeTranslation) { value,state,transaction in
+                    transaction.animation = nil
+                    state = landscape ? value.translation.width : value.translation.height
+                }.onEnded { value in
+                    let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
+                    let movement = landscape ? value.translation.width : value.translation.height
+                    saveTransitionFraction(StickerPanelLayout.fraction(stored, available: available,
+                                                landscape: landscape, translation: movement), landscape: landscape)
+                })
+            .onTapGesture(count: 2) { saveTransitionFraction(0.65,landscape: landscape) }
+            .accessibilityLabel("화면 전환 편집 패널 크기")
+            .accessibilityHint("드래그하여 조절, 두 번 탭하여 기본 크기로 복원")
+            .accessibilityAdjustableAction { direction in
+                let movement: CGFloat
+                switch direction {
+                case .increment: movement = -available * 0.05
+                case .decrement: movement = available * 0.05
+                @unknown default: return
+                }
+                let stored = landscape ? transitionLandscapeFraction : transitionPortraitFraction
+                saveTransitionFraction(StickerPanelLayout.fraction(stored,available: available,
+                    landscape: landscape,translation: movement), landscape: landscape)
+            }
+    }
+
+    @ViewBuilder
+    private func transitionEditorLayout(size: CGSize) -> some View {
+        let landscape = size.width > size.height
+        let available = max(1,(landscape ? size.width : size.height)-24)
+        let panel = available * transitionPanelFraction(landscape: landscape,available: available)
+        if landscape {
+            HStack(spacing: 0) {
+                AnyView(transitionVideoPreview).frame(width: available-panel).frame(maxHeight: .infinity)
+                transitionResizeHandle(landscape: true,available: available).frame(width: 24)
+                AnyView(transitionEditorPanel).frame(width: panel).frame(maxHeight: .infinity)
+            }
+        } else {
+            VStack(spacing: 0) {
+                AnyView(transitionVideoPreview).frame(height: available-panel).frame(maxWidth: .infinity)
+                transitionResizeHandle(landscape: false,available: available).frame(height: 24)
+                AnyView(transitionEditorPanel).frame(height: panel).frame(maxWidth: .infinity)
+            }
+        }
+    }
+
+    private var transitionVideoPreview: some View {
+        VStack(spacing: 0) {
+            AnyView(preview).frame(maxWidth: .infinity,maxHeight: .infinity)
+            transitionTransport
+        }
+    }
+
+    private var transitionTransport: some View {
+        let range = transitionReplayRange
+        return VStack(spacing: 1) {
+            HStack(spacing: 6) {
+                Text(playhead.timeLabel).font(.system(size: 11,weight: .bold,design: .monospaced))
+                Spacer(minLength: 2)
+                Button { playTransitionPreview() } label: {
+                    Label(wantsPlayback ? "일시정지" : "전환 재생",systemImage: wantsPlayback ? "pause.fill" : "play.fill")
+                        .font(.system(size: 12,weight: .bold)).padding(.horizontal,10).frame(height: 32)
+                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent,in: RoundedRectangle(cornerRadius: 8))
+                }.buttonStyle(.plain).disabled(previewLoading || previewError != nil || transitionRefreshTask != nil)
+                Spacer(minLength: 2)
+                Image(systemName: "repeat").font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
+            }
+            Slider(value: Binding(get: { min(range.upperBound,max(range.lowerBound,playhead)) },
+                                  set: { seek(to: $0) }), in: range)
+                .tint(AppTheme.accent).frame(height: 20).accessibilityLabel("전환 미리보기 재생 위치")
+        }.padding(.horizontal,10).padding(.vertical,4).background(AppTheme.surface)
+    }
+
+    private var transitionEditorPanel: some View {
+        VStack(spacing: 0) {
+            transitionHeader
+            HStack(spacing: 5) {
+                fxTabButton("전환",icon: "arrow.left.arrow.right",active: transitionTab == "전환") {
+                    transitionTab = "전환"
+                }
+                fxTabButton("길이",icon: "clock",active: transitionTab == "길이") {
+                    resetTransitionSearch(); transitionTab = "길이"
+                }
+            }.padding(.horizontal,8).padding(.vertical,3)
+            if transitionTab == "전환" { transitionBrowser }
+            else {
+                ScrollView { transitionDurationContent.padding(10) }.frame(maxHeight: .infinity)
+            }
+            Divider()
+            transitionFooter
+        }.frame(maxWidth: .infinity,maxHeight: .infinity).background(AppTheme.background)
+    }
+
+    private var transitionHeader: some View {
+        HStack(spacing: 6) {
+            Button { finishTransitionEditor(save: false) } label: {
+                Image(systemName: "xmark").font(.system(size: 14,weight: .semibold))
+                    .frame(width:44,height:44).contentShape(Rectangle())
+            }.accessibilityLabel("화면 전환 취소")
+            VStack(alignment: .leading,spacing: 2) {
+                Text("화면 전환").font(.system(size: 15,weight: .bold))
+                if let index = transitionIndex {
+                    Text("클립 \(index+1) → \(index+2)").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
+                }
+            }
+            Spacer(minLength: 0)
+            Button { finishTransitionEditor(save: true) } label: {
+                Label("완료",systemImage: "checkmark").font(.system(size:12,weight:.bold))
+                    .foregroundStyle(AppTheme.accentForeground).padding(.horizontal,12).frame(height:32)
+                    .background(AppTheme.accent,in: RoundedRectangle(cornerRadius: 9)).frame(minHeight:44)
+            }.accessibilityLabel("화면 전환 적용 완료")
+        }.buttonStyle(.plain).padding(.horizontal,8).background(AppTheme.surface)
+    }
+
+    private var transitionFavorites: Set<String> { Set(transitionFavoriteIDs.split(separator: ",").map(String.init)) }
+    private func toggleTransitionFavorite(_ id: String) {
+        var favorites = transitionFavorites
+        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
+        transitionFavoriteIDs = favorites.sorted().joined(separator: ",")
+    }
+    private func resetTransitionSearch() {
+        transitionSearchFocused = false; transitionSearchVisible = false; transitionSearch = ""
+    }
+
+    private var transitionCategoryBar: some View {
+        HStack(spacing: 5) {
+            if transitionSearchVisible {
+                HStack(spacing: 6) {
+                    Image(systemName: "magnifyingglass")
+                    TextField("\(TransitionCatalog.entries.count)개 전환 검색",text: $transitionSearch)
+                        .font(.system(size:12)).focused($transitionSearchFocused).submitLabel(.search)
+                        .onSubmit { transitionSearchFocused = false }
+                    if !transitionSearch.isEmpty {
+                        Button { transitionSearch = "" } label: { Image(systemName:"xmark.circle.fill") }
+                            .buttonStyle(.plain).accessibilityLabel("검색어 지우기")
+                    }
+                }.padding(.horizontal,8).frame(height:34)
+                    .foregroundStyle(AppTheme.secondaryText).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
+                Button("닫기") { resetTransitionSearch() }
+                    .font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent).buttonStyle(.plain)
+            } else {
+                ScrollView(.horizontal,showsIndicators: false) {
+                    HStack(spacing: 5) {
+                        ForEach(TransitionCatalog.categories,id: \.self) { category in
+                            Button { transitionCategory = category } label: {
+                                Text(category).font(.system(size:12,weight:.medium)).padding(.horizontal,10).frame(height:30)
+                                    .foregroundStyle(transitionCategory == category ? AppTheme.accentForeground : AppTheme.secondaryText)
+                                    .background(transitionCategory == category ? AppTheme.accent : AppTheme.elevated,in: Capsule())
+                                    .frame(minHeight:36)
                             }.buttonStyle(.plain)
                         }
                     }
-                    if selected != nil {
-                        let boundaryTime = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
-                        let before = min(clip.duration, max(0, clip.transitionBefore ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
-                        let after = min(next.duration, max(0, clip.transitionAfter ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
-                        VStack(alignment: .leading, spacing: 12) {
-                            Text("전환 범위").font(.headline)
-                            HStack {
-                                Text("시작 \((boundaryTime - before).timeLabel)")
-                                Spacer()
-                                Text("경계 \(boundaryTime.timeLabel)")
-                                Spacer()
-                                Text("끝 \((boundaryTime + after).timeLabel)")
-                            }.font(.caption).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
-                            HStack { Text("앞 클립 시작점"); Spacer(); Text(String(format: "경계 %.1f초 전", before)) }
-                            Slider(value: Binding(get: {
-                                min(project.clips[index].duration, max(0, project.clips[index].transitionBefore ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
-                            }, set: { project.clips[index].transitionBefore = $0 }), in: 0...max(0.001, clip.duration), onEditingChanged: { editing in
-                                if editing { pushUndo() } else { persist(); refreshPreview() }
-                            }).tint(AppTheme.accent)
-                            HStack { Text("뒤 클립 끝점"); Spacer(); Text(String(format: "경계 %.1f초 후", after)) }
-                            Slider(value: Binding(get: {
-                                min(project.clips[index + 1].duration, max(0, project.clips[index].transitionAfter ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
-                            }, set: { project.clips[index].transitionAfter = $0 }), in: 0...max(0.001, next.duration), onEditingChanged: { editing in
-                                if editing { pushUndo() } else { persist(); refreshPreview() }
-                            }).tint(AppTheme.accent)
-                            Text("슬라이더로 각 클립에 적용되는 시작점과 끝점을 조절하세요.")
-                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
+                }
+                Button {
+                    transitionSearchVisible = true; transitionSearchFocused = true
+                } label: {
+                    Image(systemName:"magnifyingglass").font(.system(size:15,weight:.semibold))
+                        .frame(width:36,height:34).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:8))
+                }.buttonStyle(.plain).accessibilityLabel("전환 검색")
+            }
+            Button { transitionSampleAutoplay.toggle() } label: {
+                Image(systemName: transitionSampleAutoplay ? "play.rectangle.fill" : "pause.rectangle")
+                    .font(.system(size:15)).foregroundStyle(transitionSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
+                    .frame(width:32,height:34)
+            }.buttonStyle(.plain).accessibilityLabel("샘플 자동 재생")
+        }.padding(.horizontal,8)
+    }
+
+    private var transitionBrowser: some View {
+        let entries = TransitionCatalog.filtered(category: transitionCategory, search: transitionSearch, favorites: transitionFavorites)
+        return VStack(spacing: 2) {
+            transitionCategoryBar
+            GeometryReader { geo in
+                ScrollView {
+                    LazyVStack(spacing: 5) {
+                        if transitionSearch.isEmpty {
+                            Button { chooseTransition(nil) } label: {
+                                HStack(spacing: 8) {
+                                    Image(systemName: "circle.slash").font(.system(size: 19)).frame(width:42,height:40)
+                                    Text("전환 없음").font(.system(size:13,weight:.semibold))
+                                    Spacer()
+                                    if transitionDraft?.kind == nil { Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
+                                }.padding(.horizontal,8).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:9))
+                            }.buttonStyle(.plain)
+                        }
+                        ForEach(entries) { entry in transitionRow(entry,viewportHeight: geo.size.height) }
+                        if entries.isEmpty {
+                            Text("전환이 없어요. 다른 카테고리나 검색어를 선택하세요.")
+                                .font(.system(size:12)).foregroundStyle(AppTheme.secondaryText).padding(20)
+                        }
+                    }.padding(.horizontal,8).padding(.vertical,5)
+                }.coordinateSpace(name:TransitionSampleThumbnail.viewport).scrollDismissesKeyboard(.interactively)
+            }
+        }.frame(maxHeight:.infinity)
+    }
+
+    private func transitionRow(_ entry: TransitionCatalog.Entry, viewportHeight: CGFloat) -> some View {
+        let selected = transitionDraft?.kind == entry.id
+        return HStack(spacing: 6) {
+            Button { chooseTransition(entry.id) } label: {
+                HStack(spacing: 9) {
+                    TransitionSampleThumbnail(entry:entry,viewportHeight:viewportHeight,
+                        autoplay:transitionSampleAutoplay && !wantsPlayback && !previewLoading)
+                    VStack(alignment:.leading,spacing:4) {
+                        Text(entry.title).font(.system(size:13,weight:selected ? .bold : .semibold)).lineLimit(1)
+                            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
+                        Text(entry.detail).font(.system(size:10)).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
+                    }
+                    Spacer(minLength:0)
+                    if selected { Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
+                }.contentShape(Rectangle())
+            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
+            Button { toggleTransitionFavorite(entry.id) } label: {
+                Image(systemName:transitionFavorites.contains(entry.id) ? "heart.fill" : "heart")
+                    .foregroundStyle(transitionFavorites.contains(entry.id) ? .pink : AppTheme.secondaryText)
+                    .font(.system(size:14,weight:.semibold)).frame(width:34,height:40)
+            }.buttonStyle(.plain).accessibilityLabel("전환 즐겨찾기")
+        }.padding(5).background(AppTheme.elevated,in: RoundedRectangle(cornerRadius:10))
+            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(selected ? AppTheme.accent : AppTheme.line,lineWidth:selected ? 2 : 1) }
+    }
+
+    private var transitionDurationContent: some View {
+        VStack(alignment:.leading,spacing:9) {
+            if let draft = transitionDraft, draft.kind != nil {
+                let timing = transitionSelectedTiming
+                let before = timing?.before ?? 0, after = timing?.after ?? 0
+                let limits = transitionLimits
+                HStack {
+                    Text("전환 길이").font(.system(size:13,weight:.bold))
+                    Spacer()
+                    Text(String(format:"%.2f초",before+after)).font(.system(size:13,weight:.bold,design:.monospaced)).foregroundStyle(AppTheme.accent)
+                }
+                transitionRangeDiagram(before:before,after:after)
+                ScrollView(.horizontal,showsIndicators:false) {
+                    HStack(spacing:5) {
+                        ForEach([0.2,0.5,1.0,1.5,2.0,3.0],id:\.self) { seconds in
+                            Button { setTransitionTotal(seconds,immediate:true) } label: {
+                                Text(String(format:"%.1f초",seconds)).font(.system(size:12,weight:.medium))
+                                    .padding(.horizontal,9).frame(height:32)
+                                    .foregroundStyle(abs(before+after-seconds)<0.04 ? AppTheme.accentForeground : AppTheme.secondaryText)
+                                    .background(abs(before+after-seconds)<0.04 ? AppTheme.accent : AppTheme.elevated,in:Capsule())
+                            }.buttonStyle(.plain)
                         }
                     }
-                } else {
-                    Text("클립 순서가 변경되어 이 전환을 편집할 수 없습니다.").foregroundStyle(AppTheme.secondaryText)
                 }
-            }.padding(20)
-            }.background(AppTheme.background).toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { transitionBoundary = nil } } }
-        }.presentationDetents([.medium, .large])
+                Slider(value:Binding(get:{ min(limits.before+limits.after,max(0, (transitionDraft?.before ?? 0)+(transitionDraft?.after ?? 0))) },
+                    set:{ setTransitionTotal($0) }),in:0...max(0.001,limits.before+limits.after),
+                    onEditingChanged:{ if !$0 { scheduleTransitionPreview(immediate:true) } })
+                    .tint(AppTheme.accent).accessibilityLabel("전체 전환 길이")
+                Divider()
+                Text("경계 앞·뒤 미세 조정").font(.system(size:13,weight:.semibold))
+                transitionSideSlider("앞 클립",value:before,limit:limits.before,isBefore:true)
+                transitionSideSlider("뒤 클립",value:after,limit:limits.after,isBefore:false)
+                if abs(before-draft.before)>0.001 || abs(after-draft.after)>0.001 {
+                    Text("인접 전환과 겹치지 않도록 실제 적용 길이를 자동으로 조절했어요.")
+                        .font(.system(size:11)).foregroundStyle(AppTheme.accent)
+                }
+                Text("영상 길이와 오디오 위치는 그대로 유지됩니다. 상대 클립은 잘라낸 영상이 노출되지 않도록 경계 프레임을 사용합니다.")
+                    .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
+            } else {
+                VStack(spacing:8) {
+                    Image(systemName:"clock").font(.system(size:26)).foregroundStyle(AppTheme.secondaryText)
+                    Text("먼저 전환을 선택하세요.").font(.system(size:13,weight:.semibold))
+                    Button("전환 선택") { transitionTab = "전환" }.font(.system(size:12)).buttonStyle(.bordered).tint(AppTheme.accent)
+                }.frame(maxWidth:.infinity).padding(20)
+            }
+        }
+    }
+
+    private func transitionSideSlider(_ title: String, value: Double, limit: Double, isBefore: Bool) -> some View {
+        VStack(spacing:2) {
+            HStack {
+                Text(title).font(.system(size:12,weight:.medium)); Spacer()
+                Text(String(format:"%.2f초",value)).font(.system(size:12,design:.monospaced)).foregroundStyle(AppTheme.accent)
+            }
+            Slider(value:Binding(get:{ min(limit,max(0,isBefore ? (transitionDraft?.before ?? 0) : (transitionDraft?.after ?? 0))) },
+                set:{ if isBefore { setTransitionTime(before:$0) } else { setTransitionTime(after:$0) } }),
+                in:0...max(0.001,limit),onEditingChanged:{ if !$0 { scheduleTransitionPreview(immediate:true) } })
+                .tint(AppTheme.accent).disabled(limit<=0.001).accessibilityLabel(title+" 전환 길이")
+        }
+    }
+
+    private func transitionRangeDiagram(before: Double, after: Double) -> some View {
+        let total = max(0.001,before+after)
+        return VStack(spacing:5) {
+            HStack {
+                Text((transitionCut-before).timeLabel)
+                Spacer()
+                Text("경계 "+transitionCut.timeLabel)
+                Spacer()
+                Text((transitionCut+after).timeLabel)
+            }.font(.system(size:10,design:.monospaced)).foregroundStyle(AppTheme.secondaryText)
+            GeometryReader { geo in
+                let split = geo.size.width * CGFloat(before/total)
+                ZStack(alignment:.leading) {
+                    HStack(spacing:0) {
+                        Rectangle().fill(AppTheme.video.opacity(0.65)).frame(width:split)
+                        Rectangle().fill(AppTheme.accent.opacity(0.65))
+                    }
+                    Rectangle().fill(.white).frame(width:2).position(x:split,y:geo.size.height/2)
+                }.clipShape(RoundedRectangle(cornerRadius:7))
+                    .overlay {
+                        HStack { Text("앞 클립"); Spacer(); Text("뒤 클립") }
+                            .font(.system(size:10,weight:.semibold)).foregroundStyle(.white).padding(.horizontal,8)
+                    }
+            }.frame(height:32)
+        }
+    }
+
+    private var transitionFooter: some View {
+        HStack(spacing:8) {
+            Button {
+                resetTransitionSearch(); transitionTab = "길이"
+            } label: {
+                Label(transitionSelectedTiming.map { String(format:"%.2f초",$0.duration) } ?? "전환 없음",
+                      systemImage:"clock").font(.system(size:12,weight:.semibold)).foregroundStyle(AppTheme.accent)
+            }.buttonStyle(.plain)
+            Spacer(minLength:0)
+            Button { toggleTransitionScope() } label: {
+                Label(transitionDraft?.allBoundaries == true ? "모든 경계" : "현재 경계",
+                      systemImage:transitionDraft?.allBoundaries == true ? "checkmark.circle.fill" : "square.stack")
+                    .font(.system(size:11,weight:.semibold))
+                    .foregroundStyle(transitionDraft?.allBoundaries == true ? AppTheme.accent : AppTheme.secondaryText)
+                    .padding(.horizontal,8).frame(height:34)
+                    .background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
+            }.buttonStyle(.plain).accessibilityLabel("모든 클립 경계에 적용")
+                .accessibilityAddTraits(transitionDraft?.allBoundaries == true ? .isSelected : [])
+        }.padding(.horizontal,10).frame(minHeight:44).background(AppTheme.surface)
     }
 
     // MARK: - 영상 효과 스튜디오
@@ -8627,6 +9121,7 @@ struct EditorView: View {
         pushUndo(); let clip = project.clips.remove(at: index); project.clips.insert(clip, at: destination); persist(); refreshPreview()
     }
     private func pausePlayback() {
+        transitionPlaybackRange = nil
         wantsPlayback = false
         player.pause()
     }
@@ -8690,6 +9185,7 @@ struct EditorView: View {
     }
 
     private func togglePlayback() {
+        if transitionDraft != nil { playTransitionPreview(); return }
         if wantsPlayback || player.timeControlStatus != .paused {
             pausePlayback()
             let stoppedAt = player.currentTime().seconds
@@ -8805,7 +9301,8 @@ struct EditorView: View {
         if let draft = colorDraft {
             snapshot.clips = draft.applying(to: snapshot.clips)
         }
-        let colorEditing = colorDraft != nil
+        if let draft = transitionDraft { snapshot.clips = draft.applying(to: snapshot.clips) }
+        let colorEditing = colorDraft != nil || transitionDraft != nil
         if !colorEditing { snapshot.clips = PreviewClipOptimizer.coalesced(snapshot.clips) }
         previewTask = Task { @MainActor in
             do {
@@ -8831,7 +9328,12 @@ struct EditorView: View {
                         MainActor.assumeIsolated {
                             guard !previewLoading, !isSeeking, time.seconds.isFinite else { return }
                             if wantsPlayback && player.timeControlStatus == .playing {
-                                playhead = min(project.duration, max(0, time.seconds))
+                                if let range = transitionPlaybackRange, time.seconds >= range.upperBound - 0.025 {
+                                    playhead = range.lowerBound
+                                    seekPreview(playAfter: true)
+                                } else {
+                                    playhead = min(project.duration, max(0, time.seconds))
+                                }
                             }
                         }
                     }
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index 341d6ceb521fb1c1b8e6cc112bdc3cea44f2b6bd..391e9415eb9888177101d98d3efc1c8ead389457 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -6,6 +6,144 @@ import CoreImage
 @testable import VideoEditApp
 
 final class ProjectModelTests: XCTestCase {
+    func testTransitionCatalogAndDraftPreserveTimeline() throws {
+        XCTAssertEqual(TransitionCatalog.entries.count, 48)
+        XCTAssertEqual(Set(TransitionCatalog.entries.map(\.id)).count, 48)
+        let legacy = ["fade_black","fade_white","slide_left","slide_right","slide_up","slide_down","zoom","blur","spin","wipe"]
+        XCTAssertTrue(legacy.allSatisfy { TransitionCatalog.byID[$0] != nil })
+        XCTAssertTrue(TransitionCatalog.filtered(category:"전체",search:"디졸브",favorites:[]).contains { $0.id == "dissolve" })
+        XCTAssertEqual(TransitionCatalog.filtered(category:"즐겨찾기",search:"",favorites:["glitch"]).map(\.id), ["glitch"])
+
+        var a = EditClip(fileName:"a",sourceDuration:5,start:1,end:4)
+        let b = EditClip(fileName:"b",sourceDuration:4,end:4)
+        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
+        a.tintFilter = "warm"
+        a.transitionOut = "fade_black"; a.transitionTarget = b.id; a.transitionDuration = 0.6
+        let source = [a,b,c]
+        let existing = try XCTUnwrap(TransitionTiming.resolved(source)[0])
+        var draft = TransitionEditDraft(left:a,right:b,existing:existing)
+        XCTAssertEqual(draft.applying(to:source),source)
+        draft.kind = "slide_left"; draft.before = 0.7; draft.after = 0.25
+        let edited = draft.applying(to:source)
+        XCTAssertEqual(edited[0].transitionTarget,b.id)
+        XCTAssertEqual(edited[0].transitionBefore,0.7)
+        XCTAssertEqual(edited[0].transitionAfter,0.25)
+        XCTAssertEqual(edited[0].tintFilter,"warm")
+        XCTAssertEqual(edited[0].start,a.start)
+        XCTAssertEqual(edited[0].end,a.end)
+        XCTAssertEqual(edited[1],b)
+        XCTAssertEqual(edited[2],c)
+        XCTAssertEqual(edited.map(\.duration),source.map(\.duration))
+        XCTAssertEqual(try JSONDecoder().decode([EditClip].self,from:JSONEncoder().encode(edited)), edited)
+        XCTAssertEqual(draft.applying(to:[b,a,c]), [b,a,c])
+        draft.allBoundaries = true
+        let all = draft.applying(to:source)
+        XCTAssertEqual(all[1].transitionTarget,c.id)
+        XCTAssertNil(all[2].transitionTarget)
+        draft.kind = nil
+        XCTAssertTrue(draft.applying(to:all).allSatisfy { $0.transitionOut == nil })
+    }
+
+    func testTransitionTimingClampsAndAvoidsAdjacentOverlap() throws {
+        var a = EditClip(fileName:"a",sourceDuration:3,end:3)
+        var b = EditClip(fileName:"b",sourceDuration:1,end:1)
+        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
+        a.transitionOut = "dissolve"; a.transitionTarget = b.id
+        a.transitionBefore = 8; a.transitionAfter = 1
+        b.transitionOut = "zoom"; b.transitionTarget = c.id
+        b.transitionBefore = 1; b.transitionAfter = 0
+        let timings = TransitionTiming.resolved([a,b,c])
+        let first = try XCTUnwrap(timings[0]), second = try XCTUnwrap(timings[1])
+        XCTAssertEqual(first.before,3,accuracy:0.001)
+        XCTAssertEqual(first.after+second.before,1,accuracy:0.001)
+        XCTAssertEqual(second.after,0)
+        a.transitionBefore = .nan
+        XCTAssertEqual(TransitionTiming.raw(left:a,right:b)?.before,0)
+        a.transitionTarget = c.id
+        XCTAssertNil(TransitionTiming.raw(left:a,right:b))
+    }
+
+    func testAllTransitionRenderersPreserveEndpointsAndOpaqueFrames() throws {
+        let bounds = CGRect(x:0,y:0,width:64,height:36)
+        let a = CIImage(color:CIColor(red:1,green:0.1,blue:0.2)).cropped(to:bounds)
+        let b = CIImage(color:CIColor(red:0.2,green:0.8,blue:1)).cropped(to:bounds)
+        let context = CIContext(options:[.useSoftwareRenderer:true])
+        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
+        func pixels(_ image: CIImage) -> [UInt8] {
+            var data = [UInt8](repeating:0,count:64*36*4)
+            data.withUnsafeMutableBytes { bytes in
+                if let buffer = bytes.baseAddress {
+                    context.render(image,toBitmap:buffer,rowBytes:64*4,bounds:bounds,format:.RGBA8,colorSpace:space)
+                }
+            }
+            return data
+        }
+        let original = pixels(a), destination = pixels(b)
+        for entry in TransitionCatalog.entries {
+            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:0)),original,entry.id)
+            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:1)),destination,entry.id)
+            for progress in [0.15,0.5,0.85] {
+                let data = pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:progress))
+                let opaque = stride(from:3,to:data.count,by:4).filter { data[$0] >= 250 }.count
+                XCTAssertGreaterThan(opaque,Int(64*36*0.98),entry.id)
+                if entry.id != "fade_black" {
+                    let nonBlack = stride(from:0,to:data.count,by:4).filter { max(data[$0],max(data[$0+1],data[$0+2])) > 20 }.count
+                    XCTAssertGreaterThan(nonBlack,Int(64*36*0.98),entry.id)
+                }
+            }
+        }
+    }
+
+    @MainActor
+    func testDissolveUsesBothClipsWithoutChangingProjectDuration() async throws {
+        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
+        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
+        defer { try? FileManager.default.removeItem(at:directory) }
+        let library = ProjectLibrary(documentsDirectory:directory)
+        var project = EditProject(name:"전환 검증",clips:[])
+        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
+        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
+        for (name,color) in [("a.mp4",UIColor.red),("b.mp4",UIColor.blue)] {
+            let image = UIGraphicsImageRenderer(size:CGSize(width:64,height:36)).image { ctx in
+                color.setFill(); ctx.fill(CGRect(x:0,y:0,width:64,height:36))
+            }
+            _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:folder.appendingPathComponent(name))
+        }
+        let a = EditClip(fileName:"a.mp4",sourceDuration:3,end:3)
+        let b = EditClip(fileName:"b.mp4",sourceDuration:3,end:3)
+        var draft = TransitionEditDraft(left:a,right:b,existing:nil)
+        draft.kind = "dissolve"; draft.before = 0.4; draft.after = 0.4
+        project.clips = draft.applying(to:[a,b])
+        let result = try await CompositionBuilder.make(project:project,library:library,quality:.p720)
+        let duration = try await result.composition.load(.duration)
+        XCTAssertEqual(duration.seconds,6,accuracy:0.05)
+        func center(_ image: CGImage) throws -> [UInt8] {
+            let sample = try XCTUnwrap(image.cropping(to:CGRect(x:CGFloat(image.width/2),y:CGFloat(image.height/2),width:1,height:1)))
+            var rgba = [UInt8](repeating:0,count:4)
+            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
+                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
+                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
+                ctx.draw(sample,in:CGRect(x:0,y:0,width:1,height:1)); return true
+            }
+            XCTAssertTrue(ok)
+            return rgba
+        }
+        for seconds in [2.9,3.0,3.1] {
+            let image = try await EditorPausedFrameRenderer.shared.frame(asset:result.composition,videoComposition:result.videoComposition,time:seconds)
+            let rgba = try center(image)
+            XCTAssertGreaterThan(rgba[0],65)
+            XCTAssertGreaterThan(rgba[2],65)
+        }
+        let generator = AVAssetImageGenerator(asset:result.composition)
+        generator.videoComposition = result.videoComposition
+        generator.requestedTimeToleranceBefore = .zero
+        generator.requestedTimeToleranceAfter = .zero
+        let (rendered,_) = try await generator.image(at:CMTime(seconds:3,preferredTimescale:600))
+        let rgba = try center(rendered)
+        XCTAssertGreaterThan(rgba[0],65)
+        XCTAssertGreaterThan(rgba[2],65)
+    }
+
     func testColorHistoryAndSelectedClipScope() throws {
         let ids = ColorFilterCatalog.entries.map(\.id)
         var recent: [String] = []
'''),
]

def git(root, *args, data=None):
    return subprocess.run(["git", "-C", str(root), *args], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

def main():
    parser = argparse.ArgumentParser(description="iOS 화면 전환 스튜디오")
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--reverse", action="store_true")
    parser.add_argument("--base", choices=[p[0] for p in PATCHES])
    args = parser.parse_args()
    root = args.repo.expanduser().resolve()
    top = git(root, "rev-parse", "--show-toplevel")
    if top.returncode:
        print("프로젝트 Git 저장소 루트에서 실행하세요.", file=sys.stderr)
        return 1
    root = Path(top.stdout.decode().strip())
    path = git(root, "rev-parse", "--git-path", "jg_transition_studio_patch.json")
    if path.returncode:
        print("Git 상태를 확인할 수 없습니다.", file=sys.stderr)
        return 1
    state = root / Path(path.stdout.decode().strip())
    base = args.base
    if args.reverse and base is None:
        try:
            base = json.loads(state.read_text())["base"]
        except (OSError, KeyError, ValueError):
            print("적용 당시 기준 기록을 찾지 못했습니다. --reverse --base canvas 또는 --reverse --base remote 를 사용하세요.", file=sys.stderr)
            return 1
    variants = [p for p in PATCHES if base is None or p[0] == base]
    if not variants:
        print("잘못된 기준입니다.", file=sys.stderr)
        return 1
    direction = ["--reverse"] if args.reverse else []
    opposite = [] if args.reverse else ["--reverse"]
    errors = []
    for key, label, patch in variants:
        data = patch.encode("utf-8")
        check = git(root, "apply", "--check", "--whitespace=nowarn", *direction, "-", data=data)
        if check.returncode:
            errors.append((label, check.stderr.decode("utf-8", errors="replace")))
            continue
        if args.check:
            print(f"화면 전환 패치 {'복원' if args.reverse else '적용'} 가능 ({label}), 파일 변경 없음")
            return 0
        applied = git(root, "apply", "--whitespace=nowarn", *direction, "-", data=data)
        if applied.returncode:
            print(applied.stderr.decode("utf-8", errors="replace"), file=sys.stderr)
            return 1
        if not args.reverse:
            try:
                state.write_text(json.dumps({"base": key}))
            except OSError:
                print(f"롤백 기준 기록 실패: --reverse --base {key} 로 복원하세요.", file=sys.stderr)
        print(f"화면 전환 패치 {'복원' if args.reverse else '적용'} 완료 ({label})")
        return 0
    for key, label, patch in variants:
        check = git(root, "apply", "--check", "--whitespace=nowarn", *opposite, "-", data=patch.encode("utf-8"))
        if not check.returncode:
            print("이미 원래 상태입니다." if args.reverse else "이미 화면 전환 패치가 적용되어 있습니다.")
            return 0
    print("패치를 적용할 수 없습니다. 기존 파일은 수정하지 않았습니다.", file=sys.stderr)
    for label, error in errors:
        print(f"[{label}]\n{error}", file=sys.stderr)
    return 1

if __name__ == "__main__":
    raise SystemExit(main())
