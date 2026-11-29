#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JG Edit Video iOS: 최신 main 기준 120종 효과 + 공통 샘플 리스트 통합 패치.

기준 GitHub main: 744f4642d98e3438ee7eaf52197a95d8d4787b38 (backup)
이 커밋의 관련 소스는 검은 화면 수정 후 기존 32종 효과 상태입니다.
별도의 120종 확장 패치 없이 이 파일만 적용하세요.

- 기존 32종 ID 유지 및 88종 실제 렌더링 구현 추가 (120종).
- 신규 카테고리 및 검색, 썸네일/설명 행 UI.
- 공통 3초 MP4 포함 및 Xcode 리소스 등록.
- 편집 영상과 샘플이 동일한 효과 렌더러를 공유합니다.
- 정적 이미지 및 보이는 셀의 동적 반복 재생, 자동 재생 제어.
- 기존 프로젝트 편집 및 검은 화면 수정 유지.
- 적용 전 전체 검사, 중복 실행 감지, --reverse로 통합 변경 복원.

저장소 루트에서:
    python3 patch_video_effect_combined.py --check
    python3 patch_video_effect_combined.py
    python3 patch_video_effect_combined.py --reverse
"""
from __future__ import annotations
import argparse
import subprocess
import sys
from pathlib import Path

BASE_COMMIT = "744f4642d98e3438ee7eaf52197a95d8d4787b38"
PATCH = r'''diff --git a/ios/VideoEditApp.xcodeproj/project.pbxproj b/ios/VideoEditApp.xcodeproj/project.pbxproj
index c5de8eff640a1d067f8e2b737fce537bf535ab57..7d2151be13ef0bf84b3ac5fe447d29a182b5a959 100644
--- a/ios/VideoEditApp.xcodeproj/project.pbxproj
+++ b/ios/VideoEditApp.xcodeproj/project.pbxproj
@@ -7,6 +7,8 @@
 	objects = {
 
 /* Begin PBXBuildFile section */
+		A00000000000000000000023 /* VideoEffectSampleCache.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000023 /* VideoEffectSampleCache.swift */; };
+		A00000000000000000000024 /* EffectSample.mp4 in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000024 /* EffectSample.mp4 */; };
 		A00000000000000000000020 /* StickerPack.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000020 /* StickerPack.swift */; };
 		A00000000000000000000021 /* StickerPackArtwork.swift in Sources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000021 /* StickerPackArtwork.swift */; };
 		A00000000000000000000022 /* StickerPack.json in Resources */ = {isa = PBXBuildFile; fileRef = B00000000000000000000022 /* StickerPack.json */; };
@@ -37,6 +39,8 @@
 /* End PBXContainerItemProxy section */
 
 /* Begin PBXFileReference section */
+		B00000000000000000000023 /* VideoEffectSampleCache.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = VideoEffectSampleCache.swift; sourceTree = "<group>"; };
+		B00000000000000000000024 /* EffectSample.mp4 */ = {isa = PBXFileReference; lastKnownFileType = file.mp4; path = EffectSample.mp4; sourceTree = "<group>"; };
 		B00000000000000000000020 /* StickerPack.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPack.swift; sourceTree = "<group>"; };
 		B00000000000000000000021 /* StickerPackArtwork.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = StickerPackArtwork.swift; sourceTree = "<group>"; };
 		B00000000000000000000022 /* StickerPack.json */ = {isa = PBXFileReference; lastKnownFileType = text.json; path = StickerPack.json; sourceTree = "<group>"; };
@@ -79,6 +83,7 @@
 				B00000000000000000000010 /* Info.plist */,
 				ABCDEF000000000000000002,
 				B00000000000000000000022 /* StickerPack.json */,
+				B00000000000000000000024 /* EffectSample.mp4 */,
 			);
 			path = VideoEditApp;
 			sourceTree = "<group>";
@@ -97,6 +102,7 @@
 			children = (
 				B00000000000000000000016 /* AudioWaveform.swift */,
 				B00000000000000000000004 /* CompositionBuilder.swift */,
+				B00000000000000000000023 /* VideoEffectSampleCache.swift */,
 				B00000000000000000000005 /* VideoExporter.swift */,
 				B00000000000000000000012 /* StillImageMovieWriter.swift */,
 			);
@@ -218,6 +224,7 @@
 			files = (
 				ABCDEF000000000000000001,
 				A00000000000000000000022 /* StickerPack.json in Resources */,
+				A00000000000000000000024 /* EffectSample.mp4 in Resources */,
 			);
 			runOnlyForDeploymentPostprocessing = 0;
 		};
@@ -250,6 +257,7 @@
 				A00000000000000000000020 /* StickerPack.swift in Sources */,
 				A00000000000000000000003 /* ProjectLibrary.swift in Sources */,
 				A00000000000000000000004 /* CompositionBuilder.swift in Sources */,
+				A00000000000000000000023 /* VideoEffectSampleCache.swift in Sources */,
 				A00000000000000000000005 /* VideoExporter.swift in Sources */,
 				A00000000000000000000006 /* Theme.swift in Sources */,
 				A00000000000000000000021 /* StickerPackArtwork.swift in Sources */,
diff --git a/ios/VideoEditApp/EffectSample.mp4 b/ios/VideoEditApp/EffectSample.mp4
new file mode 100644
index 0000000000000000000000000000000000000000..12bad88905ff587cfd4d985ba493e67d4ade7a9a
GIT binary patch
literal 54295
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
YhGj7da?E1}<tq#+z+l<d|3-WbNr5r%i~s-t

literal 0
HcmV?d00001

diff --git a/ios/VideoEditApp/Media/CompositionBuilder.swift b/ios/VideoEditApp/Media/CompositionBuilder.swift
index 1b54b75057a8f162c7a62a50047c200d40da87ad..158714369ae3af4e0be0557ec427b21de713881c 100644
--- a/ios/VideoEditApp/Media/CompositionBuilder.swift
+++ b/ios/VideoEditApp/Media/CompositionBuilder.swift
@@ -553,6 +553,547 @@ private final class FrameInstruction: NSObject, AVVideoCompositionInstructionPro
     }
 }
 
+// 신규 효과는 순수 프레임 함수로 구현합니다. 재생/정지 미리보기/내보내기가 같은 계산을 사용합니다.
+enum VideoEffectRenderer {
+    // 편집 영상과 라이브러리 샘플이 정확히 같은 효과/강도 계산을 공유합니다.
+    static func apply(_ kind: String, image: CIImage, bounds: CGRect, time: Double,
+                      duration: Double, intensity: Double = 1, timelineTime: Double? = nil) -> CIImage {
+        guard !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull, time.isFinite,
+              duration.isFinite, intensity.isFinite, intensity > 0 else { return image }
+        let amount = min(1, intensity)
+        let effectTime = max(0, time)
+        let globalTime = timelineTime.flatMap { $0.isFinite ? $0 : nil } ?? effectTime
+        let input = image.cropped(to: bounds)
+        let output = renderLegacy(kind, image: input, bounds: bounds, effectTime: effectTime,
+                                  duration: duration, timelineTime: globalTime)
+            ?? render(kind, image: input, time: effectTime, duration: duration)
+        guard let effected = output?.cropped(to: bounds), !effected.extent.isEmpty,
+              !effected.extent.isNull else { return input }
+        if amount < 1 {
+            return input.applyingFilter("CIDissolveTransition", parameters: [
+                kCIInputTargetImageKey: effected, kCIInputTimeKey: amount
+            ]).cropped(to: bounds)
+        }
+        return effected
+    }
+
+    // 기존 32개 효과 역시 별도의 미리보기용 유사 효과를 만들지 않고 여기서 렌더링합니다.
+    private static func renderLegacy(_ effect: String, image input: CIImage, bounds sourceBounds: CGRect,
+                                     effectTime: Double, duration: Double, timelineTime time: Double) -> CIImage? {
+        var image = input
+        if ["noise", "retro", "vhs"].contains(effect),
+           let grain = CIFilter(name: "CIRandomGenerator")?.outputImage {
+            let noise = grain
+                .transformed(by: CGAffineTransform(translationX: floor(time * 30), y: 0))
+                .cropped(to: sourceBounds).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: 0.12)])
+            image = noise.composited(over: image)
+            if effect == "vhs" {
+                let stripes = CIFilter(name: "CIStripesGenerator", parameters: ["inputCenter": CIVector(x: 0, y: floor(time * 4)), "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.12), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputWidth": 2, "inputSharpness": 1])?.outputImage
+                if let stripes { image = stripes.cropped(to: sourceBounds).composited(over: image) }
+            }
+            if effect == "retro" { image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(2,sourceBounds.width / 320)]).cropped(to: sourceBounds) }
+        }
+        if effect == "glitch", Int(time * 12) % 5 == 0 {
+            image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
+                .clampedToExtent().transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.015, y: 0)).cropped(to: sourceBounds)
+        }
+        if effect == "beat" {
+            image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.55 * pow(max(0, cos(time * 4 * .pi)), 6)])
+        }
+        // 모든 효과는 원본 프레임을 보존하고 미리보기와 출력에서 같은 시점에 계산합니다.
+        switch effect {
+        case "mono": image = image.applyingFilter("CIPhotoEffectMono")
+        case "noir": image = image.applyingFilter("CIPhotoEffectNoir")
+        case "fade": image = image.applyingFilter("CIPhotoEffectFade")
+        case "warm": image = image.applyingFilter("CIPhotoEffectTransfer")
+        case "cool": image = image.applyingFilter("CIPhotoEffectProcess")
+        case "sepia": image = image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.85])
+        case "vignette": image = image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.4, kCIInputRadiusKey: max(sourceBounds.width, sourceBounds.height) * 0.7])
+        case "vivid": image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.55, kCIInputContrastKey: 1.1])
+        case "dream": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.015), kCIInputIntensityKey: 0.55])
+        case "bloom": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.02), kCIInputIntensityKey: 0.9])
+        case "invert": image = image.applyingFilter("CIColorInvert")
+        case "poster": image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
+        case "mosaic": image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(8, sourceBounds.width / 45)])
+        case "blur": image = image.clampedToExtent().applyingGaussianBlur(sigma: max(2, sourceBounds.width / 150))
+        case "motion_blur": image = image.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: max(4, sourceBounds.width / 100), kCIInputAngleKey: 0])
+        case "rgb_split":
+            let red = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
+                .transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.012, y: 0)).cropped(to: sourceBounds)
+            let cyan = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0)])
+            image = red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: cyan])
+        case "swirl": image = image.applyingFilter("CITwirlDistortion", parameters: [kCIInputCenterKey: CIVector(x: sourceBounds.midX, y: sourceBounds.midY), kCIInputRadiusKey: min(sourceBounds.width, sourceBounds.height) * 0.45, kCIInputAngleKey: sin(effectTime * 2) * 2])
+        case "crystal": image = image.applyingFilter("CICrystallize", parameters: [kCIInputRadiusKey: max(5, sourceBounds.width / 70)])
+        case "comic": image = image.applyingFilter("CIComicEffect")
+        case "edges": image = image.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.5])
+        case "flash": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: pow(max(0, cos(effectTime * 2 * .pi)), 18) * 2])
+        case "flicker": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: sin(effectTime * 31) * 0.14 + sin(effectTime * 17) * 0.12])
+        case "mirror":
+            image = image.transformed(by: CGAffineTransform(translationX: sourceBounds.minX + sourceBounds.maxX, y: 0).scaledBy(x: -1, y: 1))
+        case "zoom_in", "zoom_out", "pulse_zoom", "shake":
+            let progress = min(1, effectTime / max(0.1, duration))
+            let zoom = effect == "zoom_in" ? 1 + 0.2 * progress : effect == "zoom_out" ? 1.2 - 0.2 * progress : effect == "pulse_zoom" ? 1 + 0.08 * pow(max(0, cos(effectTime * 4 * .pi)), 6) : 1.04
+            let dx = effect == "shake" ? sourceBounds.width * 0.012 * sin(effectTime * 37) : 0
+            let dy = effect == "shake" ? sourceBounds.height * 0.012 * cos(effectTime * 29) : 0
+            image = image.transformed(by: CGAffineTransform(translationX: -sourceBounds.midX, y: -sourceBounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: sourceBounds.midX + dx, y: sourceBounds.midY + dy))
+        case "noise", "retro", "vhs", "glitch", "beat": break
+        default: return nil
+        }
+        return image.cropped(to: sourceBounds)
+    }
+
+    static func render(_ kind: String, image: CIImage, time: Double, duration: Double) -> CIImage? {
+        let bounds = image.extent
+        guard !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull, time.isFinite, duration.isFinite else { return nil }
+        let frame = EffectFrame(image: image, time: CGFloat(max(0, time)))
+        guard let output = frame.render(kind, duration: CGFloat(max(0.05, duration))) else { return nil }
+        // 아트/타일/워프 필터가 일부 투명 픽셀을 만들더라도 원본 프레임으로 메웁니다.
+        return output.cropped(to: bounds).composited(over: image).cropped(to: bounds)
+    }
+
+    private struct EffectFrame {
+        let image: CIImage
+        let time: CGFloat
+        var b: CGRect { image.extent }
+        var w: CGFloat { b.width }
+        var h: CGFloat { b.height }
+        var s: CGFloat { min(w, h) }
+        var center: CIVector { CIVector(x: b.midX, y: b.midY) }
+
+        // 지원되지 않는 필터/키는 강제 언래핑하거나 KVC로 전달하지 않습니다.
+        private func filter(_ name: String, _ params: [String: Any] = [:],
+                            input: CIImage? = nil, clamp: Bool = false) -> CIImage {
+            let source = input ?? image
+            guard let effect = CIFilter(name: name), effect.inputKeys.contains(kCIInputImageKey),
+                  params.keys.allSatisfy({ effect.inputKeys.contains($0) }) else { return source }
+            effect.setValue(clamp ? source.clampedToExtent() : source, forKey: kCIInputImageKey)
+            for (key, value) in params { effect.setValue(value, forKey: key) }
+            return effect.outputImage?.cropped(to: b) ?? source
+        }
+
+        private func generated(_ name: String, _ params: [String: Any]) -> CIImage? {
+            guard let effect = CIFilter(name: name),
+                  params.keys.allSatisfy({ effect.inputKeys.contains($0) }) else { return nil }
+            for (key, value) in params { effect.setValue(value, forKey: key) }
+            return effect.outputImage
+        }
+
+        private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
+            CGRect(x: b.minX + x * w, y: b.minY + y * h, width: w * width, height: h * height)
+        }
+
+        private func overlay(_ color: CIColor, in region: CGRect, over base: CIImage) -> CIImage {
+            let area = region.intersection(b)
+            guard !area.isEmpty, !area.isNull else { return base }
+            return CIImage(color: color).cropped(to: area).composited(over: base).cropped(to: b)
+        }
+
+        private func rgba(_ r: CGFloat, _ g: CGFloat, _ blue: CGFloat, _ a: CGFloat = 1) -> CIColor {
+            CIColor(red: r, green: g, blue: blue, alpha: a)
+        }
+
+        private func wave(_ hz: CGFloat, phase: CGFloat = 0) -> CGFloat {
+            sin(time.truncatingRemainder(dividingBy: 1000) * hz * 2 * .pi + phase)
+        }
+        private func unit(_ value: CGFloat) -> CGFloat { value - floor(value) }
+        private func random(_ index: Int, salt: CGFloat) -> CGFloat {
+            unit(sin(CGFloat(index + 1) * 12.9898 + salt * 78.233) * 43758.5453)
+        }
+
+        // 이동/회전 후의 사각형이 항상 원본 크기를 덮도록 확대합니다.
+        private func camera(zoom: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0, angle: CGFloat = 0,
+                            stretchX: CGFloat = 1, stretchY: CGFloat = 1) -> CIImage {
+            let c = abs(cos(angle)), sn = abs(sin(angle))
+            let requiredX = (c * (w + 2 * abs(dx)) + sn * (h + 2 * abs(dy))) / w
+            let requiredY = (sn * (w + 2 * abs(dx)) + c * (h + 2 * abs(dy))) / h
+            let scale = max(zoom, requiredX / stretchX, requiredY / stretchY)
+            let transform = CGAffineTransform(translationX: -b.midX, y: -b.midY)
+                .concatenating(CGAffineTransform(scaleX: scale * stretchX, y: scale * stretchY))
+                .concatenating(CGAffineTransform(rotationAngle: angle))
+                .concatenating(CGAffineTransform(translationX: b.midX + dx, y: b.midY + dy))
+            return image.clampedToExtent().transformed(by: transform).cropped(to: b)
+        }
+
+        private func controls(_ saturation: CGFloat, contrast: CGFloat = 1, brightness: CGFloat = 0, input: CIImage? = nil) -> CIImage {
+            filter("CIColorControls", ["inputSaturation": saturation, "inputContrast": contrast,
+                                       "inputBrightness": brightness], input: input)
+        }
+
+        private func tone(_ r: CGFloat, _ g: CGFloat, _ blue: CGFloat,
+                          bias: (CGFloat, CGFloat, CGFloat) = (0, 0, 0),
+                          saturation: CGFloat = 1, contrast: CGFloat = 1) -> CIImage {
+            let base = controls(saturation, contrast: contrast)
+            return filter("CIColorMatrix", [
+                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
+                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
+                "inputBVector": CIVector(x: 0, y: 0, z: blue, w: 0),
+                "inputBiasVector": CIVector(x: bias.0, y: bias.1, z: bias.2, w: 0)
+            ], input: base)
+        }
+
+        private func glow(_ color: CIColor, x: CGFloat, y: CGFloat, radius: CGFloat, over base: CIImage) -> CIImage {
+            let point = CGPoint(x: b.minX + x * w, y: b.minY + y * h)
+            let area = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius).intersection(b)
+            guard !area.isEmpty, !area.isNull, radius > 0,
+                  let gradient = generated("CIRadialGradient", [
+                    "inputCenter": CIVector(cgPoint: point), "inputRadius0": 0,
+                    "inputRadius1": radius, "inputColor0": color,
+                    "inputColor1": rgba(color.red, color.green, color.blue, 0)
+                  ]) else { return base }
+            return gradient.cropped(to: area).composited(over: base).cropped(to: b)
+        }
+
+        private func stripes(width: CGFloat, angle: CGFloat = 0, alpha: CGFloat = 0.2,
+                             color: CIColor? = nil, over base: CIImage) -> CIImage {
+            guard let stripe = generated("CIStripesGenerator", [
+                "inputCenter": CIVector(x: 0, y: 0),
+                "inputColor0": color ?? rgba(0, 0, 0, alpha),
+                "inputColor1": rgba(0, 0, 0, 0),
+                "inputWidth": max(1, width), "inputSharpness": 0.9
+            ]) else { return base }
+            // CIStripesGenerator의 세로 띠를 회전해 스캔라인으로 사용합니다.
+            return stripe.transformed(by: CGAffineTransform(rotationAngle: angle)).cropped(to: b)
+                .composited(over: base).cropped(to: b)
+        }
+
+        private func blur(_ radius: CGFloat, input: CIImage? = nil) -> CIImage {
+            filter("CIGaussianBlur", ["inputRadius": max(0.5, radius)], input: input, clamp: true)
+        }
+
+        private func focus(radial: Bool) -> CIImage {
+            let blurred = blur(s * 0.045)
+            let mask: CIImage?
+            if radial {
+                mask = generated("CIRadialGradient", ["inputCenter": center,
+                    "inputRadius0": s * 0.21, "inputRadius1": s * 0.60,
+                    "inputColor0": rgba(1, 1, 1), "inputColor1": rgba(0, 0, 0)])
+            } else {
+                mask = generated("CILinearGradient", [
+                    "inputPoint0": CIVector(x: b.midX, y: b.midY + h * 0.10),
+                    "inputPoint1": CIVector(x: b.midX, y: b.maxY),
+                    "inputColor0": rgba(1, 1, 1), "inputColor1": rgba(0, 0, 0)])
+            }
+            guard var mask else { return blurred }
+            if !radial {
+                let lower = mask.transformed(by: CGAffineTransform(translationX: 0, y: b.minY + b.maxY).scaledBy(x: 1, y: -1))
+                mask = filter("CIMinimumCompositing", ["inputBackgroundImage": lower.cropped(to: b)], input: mask.cropped(to: b))
+            }
+            return filter("CIBlendWithMask", ["inputBackgroundImage": blurred, "inputMaskImage": mask.cropped(to: b)])
+        }
+
+        private func filmDust(scratches: Bool, input: CIImage? = nil) -> CIImage {
+            var result = input ?? image
+            let frame = floor(time * 9)
+            for index in 0..<12 {
+                let x = random(index, salt: frame + 1)
+                let y = random(index, salt: frame + 2)
+                let size = 0.002 + 0.005 * random(index, salt: frame + 3)
+                let color = index.isMultiple(of: 3) ? rgba(0, 0, 0, 0.42) : rgba(1, 0.96, 0.88, 0.58)
+                result = overlay(color, in: rect(x, y, size, size * w / h), over: result)
+            }
+            if scratches {
+                for index in 0..<4 {
+                    let x = random(index, salt: floor(time * 3) + 48)
+                    result = overlay(rgba(0.98, 0.88, 0.64, 0.34), in: rect(x, 0, 0.0018, 1), over: result)
+                }
+            }
+            return result
+        }
+
+        private func channelSplit(_ shift: CGFloat) -> CIImage {
+            let red = filter("CIColorMatrix", [
+                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)
+            ], input: image.clampedToExtent().transformed(by: CGAffineTransform(translationX: shift, y: 0)).cropped(to: b))
+            let cyan = filter("CIColorMatrix", ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0)],
+                              input: image.clampedToExtent().transformed(by: CGAffineTransform(translationX: -shift * 0.5, y: 0)).cropped(to: b))
+            return filter("CIAdditionCompositing", ["inputBackgroundImage": cyan], input: red)
+        }
+
+        private func shiftedPieces(blocks: Bool, thin: Bool) -> CIImage {
+            var result = image
+            let phase = floor(time * 7)
+            for index in 0..<(thin ? 12 : 6) {
+                let y = random(index, salt: phase + 10)
+                let x = blocks ? random(index, salt: phase + 23) * 0.65 : 0
+                let height: CGFloat = thin ? 0.025 : 0.09
+                let area = rect(x, y, blocks ? 0.28 : 1, height).intersection(b)
+                let dx = (random(index, salt: phase + 3) - 0.5) * w * (blocks ? 0.38 : 0.17)
+                let moved = image.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: 0)).cropped(to: area)
+                result = moved.composited(over: result).cropped(to: b)
+            }
+            return result
+        }
+
+        private func mirrored(horizontal: Bool) -> CIImage {
+            let transform = horizontal
+                ? CGAffineTransform(translationX: b.minX + b.maxX, y: 0).scaledBy(x: -1, y: 1)
+                : CGAffineTransform(translationX: 0, y: b.minY + b.maxY).scaledBy(x: 1, y: -1)
+            return image.transformed(by: transform).cropped(to: b)
+        }
+
+        private func tiled(columns: Int, rows: Int) -> CIImage {
+            var result = image
+            for row in 0..<rows {
+                for col in 0..<columns {
+                    let region = rect(CGFloat(col) / CGFloat(columns), CGFloat(row) / CGFloat(rows),
+                                      1 / CGFloat(columns), 1 / CGFloat(rows))
+                    let scale = max(region.width / w, region.height / h)
+                    let transform = CGAffineTransform(translationX: -b.midX, y: -b.midY)
+                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
+                        .concatenating(CGAffineTransform(translationX: region.midX, y: region.midY))
+                    result = image.transformed(by: transform).cropped(to: region).composited(over: result)
+                }
+            }
+            return result.cropped(to: b)
+        }
+
+        private func border(_ color: CIColor, size: CGFloat) -> CIImage {
+            let x = size / w, y = size / h
+            var result = overlay(color, in: rect(0, 0, 1, y), over: image)
+            result = overlay(color, in: rect(0, 1 - y, 1, y), over: result)
+            result = overlay(color, in: rect(0, 0, x, 1), over: result)
+            return overlay(color, in: rect(1 - x, 0, x, 1), over: result)
+        }
+
+        private func particles(_ kind: String) -> CIImage {
+            var result = image
+            let colors = [rgba(1, 0.45, 0.43, 0.85), rgba(0.32, 0.85, 1, 0.85),
+                          rgba(1, 0.83, 0.30, 0.85), rgba(0.70, 0.51, 1, 0.85)]
+            let count = kind == "rain_overlay" ? 24 : 14
+            for index in 0..<count {
+                let speed = 0.10 + 0.15 * random(index, salt: 6)
+                let initial = random(index, salt: 1)
+                let x = unit(initial + 0.03 * wave(0.45, phase: CGFloat(index)))
+                let y = unit(random(index, salt: 2) - time * (kind == "rain_overlay" ? 1.5 : speed))
+                let size = s * (0.007 + 0.012 * random(index, salt: 3))
+                let point = CGPoint(x: b.minX + w * x, y: b.minY + h * y)
+                if kind == "confetti" {
+                    let region = CGRect(x: point.x, y: point.y, width: size, height: size * 1.8)
+                    let angle = time * 2 + CGFloat(index)
+                    let piece = CIImage(color: colors[index % colors.count]).cropped(to: region)
+                        .transformed(by: CGAffineTransform(translationX: -region.midX, y: -region.midY)
+                            .concatenating(CGAffineTransform(rotationAngle: angle))
+                            .concatenating(CGAffineTransform(translationX: region.midX, y: region.midY)))
+                    result = piece.composited(over: result).cropped(to: b)
+                } else if kind == "rain_overlay" {
+                    let drop = CIImage(color: rgba(0.68, 0.88, 1, 0.35))
+                        .cropped(to: CGRect(x: -max(1, s * 0.0015), y: -s * 0.055, width: max(2, s * 0.003), height: s * 0.11))
+                        .transformed(by: CGAffineTransform(rotationAngle: -0.22)
+                            .concatenating(CGAffineTransform(translationX: point.x, y: point.y)))
+                    result = drop.composited(over: result).cropped(to: b)
+                } else if kind == "floating_bokeh" {
+                    result = glow(rgba(1, 0.79, 0.49, 0.29), x: x, y: y, radius: size * 5, over: result)
+                } else if kind == "sparkle_overlay" {
+                    let alpha = 0.2 + 0.55 * pow(abs(wave(0.6, phase: CGFloat(index))), 3)
+                    result = glow(rgba(1, 0.97, 0.75, alpha), x: x, y: y, radius: size * 2, over: result)
+                    result = overlay(rgba(1, 1, 0.92, alpha), in: CGRect(x: point.x - size * 0.12, y: point.y - size,
+                                                                          width: size * 0.24, height: size * 2), over: result)
+                    result = overlay(rgba(1, 1, 0.92, alpha), in: CGRect(x: point.x - size, y: point.y - size * 0.12,
+                                                                          width: size * 2, height: size * 0.24), over: result)
+                } else {
+                    result = glow(rgba(1, 1, 1, 0.90), x: x, y: y, radius: size, over: result)
+                }
+            }
+            return result
+        }
+
+        func render(_ kind: String, duration: CGFloat) -> CIImage? {
+            switch kind {
+            // 움직임: 모서리가 비지 않도록 확대량을 자동 보정합니다.
+            case "sway":
+                return camera(zoom: 1.04, angle: 0.045 * wave(0.35, phase: 0.7))
+            case "handheld":
+                return camera(zoom: 1.08, dx: w * (0.017 * wave(1.3) + 0.008 * wave(3.7)),
+                              dy: h * 0.018 * wave(1.7, phase: 0.8), angle: 0.014 * wave(2.2))
+            case "impact_zoom":
+                let phase = unit(time * 0.9)
+                return camera(zoom: 1 + 0.29 * exp(-phase * 7))
+            case "breathing_zoom":
+                return camera(zoom: 1.075 + 0.06 * wave(0.25, phase: 0.6))
+            case "pendulum":
+                return camera(zoom: 1.16, dx: w * 0.065 * wave(0.45, phase: 0.8))
+            case "vertical_drift":
+                return camera(zoom: 1.15, dy: h * 0.06 * sin(min(1, time / duration) * 2 * .pi + 0.8))
+            case "orbit":
+                return camera(zoom: 1.16, dx: w * 0.05 * wave(0.35),
+                              dy: h * 0.05 * wave(0.35, phase: .pi / 2), angle: 0.035 * wave(0.35))
+            case "elastic_zoom":
+                let phase = unit(time * 0.7)
+                return camera(zoom: 1.12 + 0.12 * exp(-phase * 3) * cos(phase * 5 * .pi),
+                              stretchX: 1 + 0.055 * wave(1.4), stretchY: 1 - 0.04 * wave(1.4))
+
+            // 필름
+            case "film_dust": return filmDust(scratches: false)
+            case "film_scratches": return filmDust(scratches: true)
+            case "super8":
+                let vintage = tone(1.08, 0.94, 0.78, bias: (0.035, 0.015, 0), saturation: 0.78, contrast: 1.16)
+                let v = filter("CIVignette", ["inputIntensity": 1.1, "inputRadius": s * 0.65], input: vintage)
+                return filmDust(scratches: true, input: v)
+            case "washed_90s": return tone(0.96, 0.97, 0.90, bias: (0.10, 0.07, 0.12), saturation: 0.68, contrast: 0.86)
+            case "matte_film": return controls(0.65, contrast: 0.78, brightness: 0.06, input: filter("CIPhotoEffectTonal"))
+            case "film_burn":
+                let x = 0.12 + 0.13 * wave(0.45)
+                return glow(rgba(1, 0.36, 0.08, 0.78), x: x, y: 0.75, radius: s * 0.8, over: image)
+
+            // 조명: 전부 프레임 상대 좌표로 계산해 세로/가로 영상과 내보내기 해상도에 대응합니다.
+            case "light_leak": return glow(rgba(1, 0.25, 0.22, 0.56), x: -0.09, y: 0.4 + 0.28 * wave(0.4), radius: w * 0.70, over: image)
+            case "golden_flare":
+                let x = 0.85 + 0.15 * wave(0.20)
+                let lit = glow(rgba(1, 0.89, 0.55, 0.65), x: x, y: 0.89, radius: s * 0.9, over: image)
+                return glow(rgba(1, 0.64, 0.28, 0.22), x: 0.35, y: 0.35, radius: s * 0.22, over: lit)
+            case "blue_flare": return glow(rgba(0.36, 0.71, 1, 0.65), x: 0.72 + 0.18 * wave(0.3), y: 0.8, radius: s * 0.7, over: image)
+            case "soft_spotlight":
+                let dark = controls(0.92, contrast: 1.1, brightness: -0.14)
+                return glow(rgba(1, 0.95, 0.83, 0.48), x: 0.5 + 0.25 * wave(0.27), y: 0.65, radius: s * 0.62, over: dark)
+            case "rainbow_leak":
+                var result = image
+                let colors = [rgba(1, 0.16, 0.33, 0.4), rgba(1, 0.82, 0.2, 0.4), rgba(0.2, 0.85, 0.64, 0.4), rgba(0.27, 0.47, 1, 0.4)]
+                for index in colors.indices {
+                    result = glow(colors[index], x: CGFloat(index) / 3 + 0.10 * wave(0.25), y: 0.9, radius: s * 0.52, over: result)
+                }
+                return result
+            case "neon_glow":
+                let neon = filter("CIHueAdjust", ["inputAngle": 0.45 * wave(0.30)], input: controls(1.8, contrast: 1.25))
+                return filter("CIBloom", ["inputRadius": s * 0.025, "inputIntensity": 0.9], input: neon, clamp: true)
+            case "soft_halo": return glow(rgba(1, 0.96, 0.86, 0.38), x: 0.5, y: 0.5, radius: s * 0.77, over: image)
+            case "duotone_light":
+                let left = glow(rgba(0.96, 0.22, 0.60, 0.5), x: 0.06, y: 0.6, radius: w * 0.82, over: image)
+                return glow(rgba(0.14, 0.73, 1, 0.45), x: 0.97, y: 0.4 + 0.2 * wave(0.25), radius: w * 0.68, over: left)
+            case "light_sweep":
+                return glow(rgba(1, 1, 0.9, 0.48), x: unit(time * 0.36 + 0.2), y: 0.55, radius: s * 0.56, over: image)
+            case "prism_light":
+                let base = channelSplit(s * (0.003 + 0.006 * abs(wave(0.6))))
+                return glow(rgba(0.8, 0.55, 1, 0.36), x: 0.8, y: 0.7, radius: s * 0.6, over: base)
+
+            // 색감
+            case "teal_orange":
+                let toned = filter("CIColorMatrix", [
+                    "inputRVector": CIVector(x: 1.14, y: 0.04, z: -0.10, w: 0),
+                    "inputGVector": CIVector(x: -0.04, y: 1.04, z: 0.05, w: 0),
+                    "inputBVector": CIVector(x: -0.13, y: 0.21, z: 0.93, w: 0),
+                    "inputBiasVector": CIVector(x: 0.01, y: 0.025, z: 0.02, w: 0)
+                ])
+                return controls(1.15, contrast: 1.12, input: toned)
+            case "pastel": return tone(0.9, 0.93, 1, bias: (0.12, 0.12, 0.10), saturation: 0.60, contrast: 0.85)
+            case "sakura": return tone(1.07, 0.86, 1.03, bias: (0.09, 0.025, 0.08), saturation: 0.86, contrast: 0.92)
+            case "ocean": return tone(0.81, 1.01, 1.16, bias: (0, 0.04, 0.055), saturation: 1.06)
+            case "earth": return tone(1.04, 0.98, 0.72, bias: (0.035, 0.025, 0), saturation: 0.76, contrast: 1.08)
+            case "moonlight": return tone(0.68, 0.81, 1.13, bias: (0, 0, 0.05), saturation: 0.54, contrast: 1.24)
+            case "golden_hour": return tone(1.13, 1.02, 0.70, bias: (0.085, 0.025, 0), saturation: 1.08, contrast: 0.97)
+            case "lavender": return tone(1.01, 0.82, 1.14, bias: (0.05, 0.045, 0.09), saturation: 0.72, contrast: 0.94)
+            case "high_contrast": return controls(1.13, contrast: 1.55)
+            case "hue_cycle": return filter("CIHueAdjust", ["inputAngle": unit(time * 0.22 + 0.16) * 2 * CGFloat.pi])
+
+            // 왜곡
+            case "fisheye": return filter("CIBumpDistortion", ["inputCenter": center, "inputRadius": s * 0.72, "inputScale": 0.65], clamp: true)
+            case "pinch": return filter("CIPinchDistortion", ["inputCenter": center, "inputRadius": s * 0.70, "inputScale": 0.62], clamp: true)
+            case "ripple":
+                return filter("CIBumpDistortionLinear", ["inputCenter": CIVector(x: b.midX, y: b.midY + h * 0.27 * wave(0.55)),
+                    "inputRadius": s * 0.22, "inputAngle": 0.3, "inputScale": 0.42 * wave(0.8, phase: 0.9)], clamp: true)
+            case "vortex": return filter("CIVortexDistortion", ["inputCenter": center, "inputRadius": s * 0.68, "inputAngle": 2.1 + 1.2 * wave(0.45)], clamp: true)
+            case "torus": return filter("CITorusLensDistortion", ["inputCenter": center, "inputRadius": s * 0.33, "inputWidth": s * 0.15, "inputRefraction": 1.35], clamp: true)
+            case "stretch_h": return camera(stretchX: 1.28)
+            case "stretch_v": return camera(stretchY: 1.28)
+            case "circular_wrap": return filter("CICircularWrap", ["inputCenter": center, "inputRadius": s * 0.38, "inputAngle": 0.8])
+            case "glass_blocks":
+                let glass = filter("CIPixellate", ["inputCenter": center, "inputScale": max(5, s / 18)])
+                return stripes(width: max(1, s / 36), alpha: 0.10, over: controls(0.92, contrast: 1.22, input: glass))
+            case "hex_glass": return filter("CIHexagonalPixellate", ["inputCenter": center, "inputScale": max(5, s / 20)])
+            case "wobble":
+                return filter("CIBumpDistortion", ["inputCenter": CIVector(x: b.midX + w * 0.13 * wave(0.65), y: b.midY + h * 0.10 * wave(0.8)),
+                    "inputRadius": s * 0.65, "inputScale": 0.35 * wave(0.9, phase: 0.9)], clamp: true)
+
+            // 블러
+            case "zoom_blur": return filter("CIZoomBlur", ["inputCenter": center, "inputAmount": 22], clamp: true)
+            case "vertical_blur": return filter("CIMotionBlur", ["inputRadius": s * 0.04, "inputAngle": CGFloat.pi / 2], clamp: true)
+            case "diagonal_blur": return filter("CIMotionBlur", ["inputRadius": s * 0.045, "inputAngle": CGFloat.pi / 4], clamp: true)
+            case "disc_blur": return filter("CIDiscBlur", ["inputRadius": max(2, s * 0.026)], clamp: true)
+            case "soft_focus": return filter("CIGloom", ["inputRadius": s * 0.045, "inputIntensity": 0.75], clamp: true)
+            case "tilt_shift": return focus(radial: false)
+            case "radial_focus": return focus(radial: true)
+            case "blur_pulse": return blur(s * (0.009 + 0.035 * (0.5 + 0.5 * wave(0.8))))
+
+            // 디지털: 실제 소스의 채널/영역을 변형하며 이전 프레임 저장을 요구하지 않습니다.
+            case "scanlines": return stripes(width: max(1, s * 0.006), angle: .pi / 2, alpha: 0.16 + 0.06 * wave(0.8), over: image)
+            case "crt_green":
+                let green = tone(0.28, 1.1, 0.32, bias: (0, 0.05, 0), saturation: 0, contrast: 1.28)
+                return stripes(width: max(1, s * 0.006), angle: .pi / 2, alpha: 0.24 + 0.04 * wave(0.5), over: green)
+            case "pixel_wave": return filter("CIPixellate", ["inputCenter": center, "inputScale": max(2, s * (0.022 + 0.018 * wave(0.8)))])
+            case "rgb_wave": return channelSplit(s * (0.009 + 0.018 * abs(wave(1.2))))
+            case "signal_shift": return shiftedPieces(blocks: false, thin: false)
+            case "datamosh_style": return shiftedPieces(blocks: true, thin: false)
+            case "pixel_sort_style": return shiftedPieces(blocks: false, thin: true)
+            case "digital_grid":
+                let line = stripes(width: max(1, s / 48), alpha: 0.14, over: image)
+                return stripes(width: max(1, s / 48), angle: .pi / 2, alpha: 0.14, over: line)
+            case "blueprint_screen":
+                let blue = tone(0.38, 0.77, 1.24, bias: (0.015, 0.08, 0.18), saturation: 0.1, contrast: 1.15)
+                return stripes(width: max(1, s / 32), angle: .pi / 2, alpha: 0.16, color: rgba(0.52, 0.90, 1, 0.14), over: blue)
+
+            // 아트
+            case "ink":
+                let lines = filter("CILineOverlay", ["inputNRNoiseLevel": 0.05, "inputEdgeIntensity": 0.75, "inputThreshold": 0.12, "inputContrast": 45])
+                return lines.composited(over: CIImage(color: .white).cropped(to: b))
+            case "pencil":
+                let gray = controls(0)
+                let inverse = filter("CIColorInvert", input: gray)
+                let soft = blur(s * 0.012, input: inverse)
+                return filter("CIColorDodgeBlendMode", ["inputBackgroundImage": gray], input: soft)
+            case "halftone": return filter("CICMYKHalftone", ["inputCenter": center, "inputWidth": max(4, s / 90), "inputAngle": 0.2, "inputSharpness": 0.75])
+            case "pointillism": return filter("CIPointillize", ["inputCenter": center, "inputRadius": max(3, s / 110)])
+            case "woodcut": return filter("CIHatchedScreen", ["inputCenter": center, "inputWidth": max(4, s / 85), "inputAngle": 0.65, "inputSharpness": 0.9], input: controls(0, contrast: 1.35))
+            case "pop_art": return controls(1.8, contrast: 1.28, input: filter("CIColorPosterize", ["inputLevels": 4]))
+
+            // 분할과 반사
+            case "mirror_vertical": return mirrored(horizontal: false)
+            case "mirror_left": return mirrored(horizontal: true).cropped(to: rect(0.5, 0, 0.5, 1)).composited(over: image)
+            case "mirror_right": return mirrored(horizontal: true).cropped(to: rect(0, 0, 0.5, 1)).composited(over: image)
+            case "mirror_top": return mirrored(horizontal: false).cropped(to: rect(0, 0, 1, 0.5)).composited(over: image)
+            case "mirror_bottom": return mirrored(horizontal: false).cropped(to: rect(0, 0.5, 1, 0.5)).composited(over: image)
+            case "split_two": return tiled(columns: 2, rows: 1)
+            case "split_four": return tiled(columns: 2, rows: 2)
+            case "kaleidoscope": return filter("CIKaleidoscope", ["inputCenter": center, "inputCount": 6, "inputAngle": time * 0.32], clamp: true)
+            case "triangle_tile": return filter("CITriangleTile", ["inputCenter": center, "inputWidth": s * 0.35, "inputAngle": time * 0.25], clamp: true)
+
+            // 프레임과 오버레이
+            case "cinema_bars":
+                return overlay(.black, in: rect(0, 0.88, 1, 0.12), over: overlay(.black, in: rect(0, 0, 1, 0.12), over: image))
+            case "white_border": return border(.white, size: s * 0.035)
+            case "black_border": return border(.black, size: s * 0.045)
+            case "film_frame":
+                var result = overlay(.black, in: rect(0, 0, 0.075, 1), over: image)
+                result = overlay(.black, in: rect(0.925, 0, 0.075, 1), over: result)
+                for index in 0..<8 {
+                    let y = (CGFloat(index) + 0.3) / 8
+                    result = overlay(rgba(0.86, 0.80, 0.68), in: rect(0.018, y, 0.039, 0.065), over: result)
+                    result = overlay(rgba(0.86, 0.80, 0.68), in: rect(0.943, y, 0.039, 0.065), over: result)
+                }
+                return result
+            case "viewfinder":
+                var result = image
+                let color = rgba(1, 1, 1, 0.82)
+                for x in [CGFloat(0.06), 0.83] {
+                    for y in [CGFloat(0.08), 0.89] {
+                        result = overlay(color, in: rect(x, y, 0.11, 0.006), over: result)
+                    }
+                }
+                for x in [CGFloat(0.06), 0.934] {
+                    for y in [CGFloat(0.08), 0.81] {
+                        result = overlay(color, in: rect(x, y, 0.006, 0.086), over: result)
+                    }
+                }
+                result = overlay(color, in: rect(0.48, 0.497, 0.04, 0.006), over: result)
+                return overlay(color, in: rect(0.497, 0.48, 0.006, 0.04), over: result)
+            case "letterbox_pulse":
+                let bar = 0.06 + 0.045 * (0.5 + 0.5 * wave(0.4))
+                return overlay(.black, in: rect(0, 1 - bar, 1, bar), over: overlay(.black, in: rect(0, 0, 1, bar), over: image))
+            case "confetti", "snow_overlay", "rain_overlay", "floating_bokeh", "sparkle_overlay": return particles(kind)
+            default: return nil
+            }
+        }
+    }
+}
+
 @objc(FrameVideoCompositor) private final class FrameCompositor: NSObject, AVVideoCompositing {
     private let context = CIContext(options: [.cacheIntermediates: false])
     // Core Image는 BGRA뿐 아니라 카메라의 네이티브 YUV 프레임도 직접 입력받을 수 있습니다.
@@ -644,81 +1185,12 @@ private final class FrameInstruction: NSObject, AVVideoCompositionInstructionPro
                 }
                 let localTime = max(0, time - plane.start)
                 for activeEffect in plane.clip.allEffects {
-                let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
-                let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
-                let originalImage = image
-                let intensity = min(1, max(0, activeEffect.intensity))
-                let effectTime = max(0, localTime - effectStart)
-                if localTime >= effectStart && localTime < effectEnd && intensity > 0 {
-                if activeEffect.kind == "noise" || activeEffect.kind == "retro" || activeEffect.kind == "vhs" {
-                    let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
-                        .transformed(by: CGAffineTransform(translationX: floor(time * 30), y: 0))
-                        .cropped(to: sourceBounds).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: 0.12)])
-                    image = noise.composited(over: image)
-                    if activeEffect.kind == "vhs" {
-                        let stripes = CIFilter(name: "CIStripesGenerator", parameters: ["inputCenter": CIVector(x: 0, y: floor(time * 4)), "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.12), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputWidth": 2, "inputSharpness": 1])?.outputImage
-                        if let stripes { image = stripes.cropped(to: sourceBounds).composited(over: image) }
-                    }
-                    if activeEffect.kind == "retro" { image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(2,sourceBounds.width / 320)]).cropped(to: sourceBounds) }
-                }
-                if activeEffect.kind == "glitch", Int(time * 12) % 5 == 0 {
-                    image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
-                        .clampedToExtent().transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.015, y: 0)).cropped(to: sourceBounds)
-                }
-                if activeEffect.kind == "beat" {
-                    image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.55 * pow(max(0, cos(time * 4 * .pi)), 6)])
-                }
-                // 모든 효과는 원본 프레임을 보존하고 미리보기와 출력에서 같은 시점에 계산합니다.
-                let effect = activeEffect.kind
-                switch effect {
-                case "mono": image = image.applyingFilter("CIPhotoEffectMono")
-                case "noir": image = image.applyingFilter("CIPhotoEffectNoir")
-                case "fade": image = image.applyingFilter("CIPhotoEffectFade")
-                case "warm": image = image.applyingFilter("CIPhotoEffectTransfer")
-                case "cool": image = image.applyingFilter("CIPhotoEffectProcess")
-                case "sepia": image = image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.85])
-                case "vignette": image = image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.4, kCIInputRadiusKey: max(sourceBounds.width, sourceBounds.height) * 0.7])
-                case "vivid": image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.55, kCIInputContrastKey: 1.1])
-                case "dream": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.015), kCIInputIntensityKey: 0.55])
-                case "bloom": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.02), kCIInputIntensityKey: 0.9])
-                case "invert": image = image.applyingFilter("CIColorInvert")
-                case "poster": image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
-                case "mosaic": image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(8, sourceBounds.width / 45)])
-                case "blur": image = image.clampedToExtent().applyingGaussianBlur(sigma: max(2, sourceBounds.width / 150))
-                case "motion_blur": image = image.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: max(4, sourceBounds.width / 100), kCIInputAngleKey: 0])
-                case "rgb_split":
-                    let red = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
-                        .transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.012, y: 0)).cropped(to: sourceBounds)
-                    let cyan = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0)])
-                    image = red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: cyan])
-                case "swirl": image = image.applyingFilter("CITwirlDistortion", parameters: [kCIInputCenterKey: CIVector(x: sourceBounds.midX, y: sourceBounds.midY), kCIInputRadiusKey: min(sourceBounds.width, sourceBounds.height) * 0.45, kCIInputAngleKey: sin(effectTime * 2) * 2])
-                case "crystal": image = image.applyingFilter("CICrystallize", parameters: [kCIInputRadiusKey: max(5, sourceBounds.width / 70)])
-                case "comic": image = image.applyingFilter("CIComicEffect")
-                case "edges": image = image.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.5])
-                case "flash": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: pow(max(0, cos(effectTime * 2 * .pi)), 18) * 2])
-                case "flicker": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: sin(effectTime * 31) * 0.14 + sin(effectTime * 17) * 0.12])
-                case "mirror":
-                    image = image.transformed(by: CGAffineTransform(translationX: sourceBounds.minX + sourceBounds.maxX, y: 0).scaledBy(x: -1, y: 1))
-                case "zoom_in", "zoom_out", "pulse_zoom", "shake":
-                    let progress = min(1, effectTime / max(0.1, effectEnd - effectStart))
-                    let zoom = effect == "zoom_in" ? 1 + 0.2 * progress : effect == "zoom_out" ? 1.2 - 0.2 * progress : effect == "pulse_zoom" ? 1 + 0.08 * pow(max(0, cos(effectTime * 4 * .pi)), 6) : 1.04
-                    let dx = effect == "shake" ? sourceBounds.width * 0.012 * sin(effectTime * 37) : 0
-                    let dy = effect == "shake" ? sourceBounds.height * 0.012 * cos(effectTime * 29) : 0
-                    image = image.transformed(by: CGAffineTransform(translationX: -sourceBounds.midX, y: -sourceBounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: sourceBounds.midX + dx, y: sourceBounds.midY + dy))
-                default: break
-                }
-                // 블러/이동 효과는 무한 또는 확대된 extent를 만들 수 있어 다음 효과 전에 원래 프레임으로 제한합니다.
-                let effected = image.cropped(to: sourceBounds)
-                if effected.extent.isEmpty || effected.extent.isNull {
-                    image = originalImage
-                } else if intensity < 1 {
-                    image = originalImage.applyingFilter("CIDissolveTransition", parameters: [
-                        kCIInputTargetImageKey: effected, kCIInputTimeKey: intensity
-                    ]).cropped(to: sourceBounds)
-                } else {
-                    image = effected
-                }
-                }
+                    let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
+                    let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
+                    guard localTime >= effectStart, localTime < effectEnd, activeEffect.intensity > 0 else { continue }
+                    image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
+                                                      time: localTime - effectStart, duration: effectEnd - effectStart,
+                                                      intensity: activeEffect.intensity, timelineTime: time)
                 }
                 image = image.cropped(to: sourceBounds)
                 let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
diff --git a/ios/VideoEditApp/Media/VideoEffectSampleCache.swift b/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
new file mode 100644
index 0000000000000000000000000000000000000000..eb307a3a0489585008b7bd406bf12eca828d6905
--- /dev/null
+++ b/ios/VideoEditApp/Media/VideoEffectSampleCache.swift
@@ -0,0 +1,141 @@
+import AVFoundation
+import CoreImage
+import Foundation
+
+// 앱에 포함된 한 개의 무음 샘플 영상만 사용합니다.
+// EffectSample.mp4는 해안 도시와 움직이는 전차를 코드로 그린 자체 제작 3초 일러스트 영상입니다.
+// 실제 효과 렌더러를 작은 해상도에서 실행하며, 셀별 AVPlayer나 120개의 MP4를 만들지 않습니다.
+actor VideoEffectSampleCache {
+    static let shared = VideoEffectSampleCache()
+    static let duration: Double = 3
+    static let fps: Double = 12
+    static let frameCount = 36
+    static let posterIndex = 15
+    static var sampleURL: URL? { Bundle.main.url(forResource: "EffectSample", withExtension: "mp4") }
+
+    struct Preview: @unchecked Sendable {
+        let frames: [CGImage]
+        let interval: Double
+
+        func frame(at date: Date) -> CGImage? {
+            guard !frames.isEmpty else { return nil }
+            guard frames.count > 1, interval > 0 else { return frames.first }
+            let cycle = Double(frames.count) * interval
+            let offset = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
+            let index = min(frames.count - 1, max(0, Int(offset / interval)))
+            return frames[index]
+        }
+    }
+
+    private final class CachedPreview {
+        let preview: Preview
+        init(_ preview: Preview) { self.preview = preview }
+    }
+
+    private enum SampleError: Error { case missingResource, missingFrame }
+
+    private let context = CIContext(options: [.cacheIntermediates: false])
+    private let cache = NSCache<NSString, CachedPreview>()
+    private var sourceTask: Task<[CGImage], Error>?
+    private var posterTask: Task<CGImage, Error>?
+
+    init() {
+        // 고해상도 프로젝트 영상과 별개로 작은 썸네일만 메모리에 캐시합니다.
+        cache.totalCostLimit = 40 * 1024 * 1024
+        cache.countLimit = 44
+    }
+
+    // 정지 썸네일은 영상의 한 프레임만 먼저 가져옵니다.
+    private func posterSource() async throws -> CGImage {
+        if let posterTask { return try await posterTask.value }
+        let task = Task.detached(priority: .utility) { () async throws -> CGImage in
+            guard let url = Self.sampleURL else { throw SampleError.missingResource }
+            let generator = Self.generator(url)
+            let (image, _) = try await generator.image(at: Self.presentationTime(Self.posterIndex))
+            return image
+        }
+        posterTask = task
+        do {
+            return try await task.value
+        } catch {
+            posterTask = nil
+            throw error
+        }
+    }
+
+    // 여러 셀이 동시에 요청해도 영상은 12fps의 공통 프레임들로 한 번만 디코딩됩니다.
+    private func loopSource() async throws -> [CGImage] {
+        if let sourceTask { return try await sourceTask.value }
+        let task = Task.detached(priority: .utility) { () async throws -> [CGImage] in
+            guard let url = Self.sampleURL else { throw SampleError.missingResource }
+            let generator = Self.generator(url)
+            var frames: [CGImage] = []
+            frames.reserveCapacity(Self.frameCount)
+            for index in 0..<Self.frameCount {
+                try Task.checkCancellation()
+                let (image, _) = try await generator.image(at: Self.presentationTime(index))
+                frames.append(image)
+            }
+            return frames
+        }
+        sourceTask = task
+        do {
+            return try await task.value
+        } catch {
+            sourceTask = nil
+            throw error
+        }
+    }
+
+    private static func presentationTime(_ index: Int) -> CMTime {
+        // 샘플은 24fps이므로 2프레임씩 건너뛰어 정확한 디코딩 시점을 사용합니다.
+        CMTime(value: Int64(index * 2), timescale: 24)
+    }
+
+    private static func generator(_ url: URL) -> AVAssetImageGenerator {
+        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
+        generator.appliesPreferredTrackTransform = true
+        generator.maximumSize = CGSize(width: 384, height: 216)
+        generator.requestedTimeToleranceBefore = .zero
+        generator.requestedTimeToleranceAfter = .zero
+        return generator
+    }
+
+    func preview(kind: String, animated: Bool) async throws -> Preview {
+        let key = "\(kind):\(animated ? "loop" : "poster")" as NSString
+        if let hit = cache.object(forKey: key) { return hit.preview }
+        try Task.checkCancellation()
+        let originals: [CGImage]
+        if animated { originals = try await loopSource() }
+        else { originals = [try await posterSource()] }
+        try Task.checkCancellation()
+        // await 사이에 다른 셀이 같은 캐시를 채웠을 수 있습니다.
+        if let hit = cache.object(forKey: key) { return hit.preview }
+        var images: [CGImage] = []
+        images.reserveCapacity(originals.count)
+        for (index, original) in originals.enumerated() {
+            try Task.checkCancellation()
+            let sampleIndex = animated ? index : Self.posterIndex
+            let frame = try autoreleasepool {
+                let source = CIImage(cgImage: original)
+                let time = Double(sampleIndex) / Self.fps
+                let rendered = VideoEffectRenderer.apply(kind, image: source, bounds: source.extent,
+                                                          time: time, duration: Self.duration)
+                // 실제 프레임과 동일한 효과이되, 화면에 표시하는 크기만 줄입니다.
+                let scaled = rendered.transformed(by: CGAffineTransform(scaleX: 240 / source.extent.width,
+                                                                         y: 135 / source.extent.height))
+                let bounds = CGRect(x: 0, y: 0, width: 240, height: 135)
+                guard let cg = context.createCGImage(scaled, from: bounds) else { throw SampleError.missingFrame }
+                return cg
+            }
+            images.append(frame)
+            // 다른 보이는 셀의 정지 썸네일과 스크롤 취소 요청에 실행 기회를 줍니다.
+            await Task.yield()
+        }
+        try Task.checkCancellation()
+        let preview = Preview(frames: images, interval: 1 / Self.fps)
+        let cost = images.reduce(0) { $0 + $1.bytesPerRow * $1.height }
+        cache.setObject(CachedPreview(preview), forKey: key, cost: cost)
+        return preview
+    }
+}
diff --git a/ios/VideoEditApp/Models/Project.swift b/ios/VideoEditApp/Models/Project.swift
index c48bb451095aaaf7b75ee73480b6c550a21f4673..89670a70b1f0b11eba09403df524567d70f3726a 100644
--- a/ios/VideoEditApp/Models/Project.swift
+++ b/ios/VideoEditApp/Models/Project.swift
@@ -700,6 +700,173 @@ struct CubeLUT {
     }
 }
 
+// 효과 ID는 프로젝트 파일에 저장되므로 이름/카테고리가 바뀌어도 동일하게 유지합니다.
+enum VideoEffectCatalog {
+    enum Category: String, CaseIterable {
+        case motion = "움직임"
+        case film = "필름"
+        case light = "빛과 조명"
+        case color = "색감"
+        case distortion = "왜곡"
+        case blur = "블러"
+        case digital = "디지털"
+        case art = "아트"
+        case mirror = "분할과 반사"
+        case frame = "프레임과 오버레이"
+    }
+
+    struct Entry: Identifiable, Equatable {
+        let id: String
+        let title: String
+        let detail: String
+        let icon: String
+        let animated: Bool
+        let category: Category
+    }
+
+    static let entries: [Entry] = [
+        Entry(id: "zoom_in", title: "슬로 줌 인", detail: "화면이 천천히 가까워져요", icon: "plus.magnifyingglass", animated: true, category: .motion),
+        Entry(id: "zoom_out", title: "슬로 줌 아웃", detail: "화면이 천천히 멀어져요", icon: "minus.magnifyingglass", animated: true, category: .motion),
+        Entry(id: "pulse_zoom", title: "비트 줌", detail: "리듬에 맞춰 화면이 튕겨요", icon: "waveform.path", animated: true, category: .motion),
+        Entry(id: "shake", title: "흔들림", detail: "카메라가 빠르게 흔들려요", icon: "camera.viewfinder", animated: true, category: .motion),
+        Entry(id: "flash", title: "플래시", detail: "주기적으로 밝은 빛이 터져요", icon: "bolt.fill", animated: true, category: .motion),
+        Entry(id: "flicker", title: "필름 깜빡임", detail: "낡은 필름처럼 밝기가 변해요", icon: "bolt", animated: true, category: .motion),
+        Entry(id: "beat", title: "비트 밝기", detail: "박자처럼 밝기가 맥동해요", icon: "waveform", animated: true, category: .motion),
+        Entry(id: "sway", title: "부드러운 흔들림", detail: "화면이 부드럽게 좌우로 기울어요", icon: "wind", animated: true, category: .motion),
+        Entry(id: "handheld", title: "핸드헬드", detail: "손에 든 카메라처럼 흔들려요", icon: "hand.raised", animated: true, category: .motion),
+        Entry(id: "impact_zoom", title: "임팩트 줌", detail: "순간적으로 강하게 확대돼요", icon: "scope", animated: true, category: .motion),
+        Entry(id: "breathing_zoom", title: "호흡 줌", detail: "숨 쉬듯 천천히 확대·축소돼요", icon: "lungs", animated: true, category: .motion),
+        Entry(id: "pendulum", title: "좌우 진자", detail: "진자처럼 좌우로 움직여요", icon: "arrow.left.and.right", animated: true, category: .motion),
+        Entry(id: "vertical_drift", title: "상하 드리프트", detail: "상하로 부드럽게 이동해요", icon: "arrow.up.and.down", animated: true, category: .motion),
+        Entry(id: "orbit", title: "오비트", detail: "중심을 따라 원을 그리며 움직여요", icon: "arrow.triangle.2.circlepath", animated: true, category: .motion),
+        Entry(id: "elastic_zoom", title: "탄성 줌", detail: "탄성 있게 확대되고 늘어나요", icon: "arrow.up.left.and.down.right.magnifyingglass", animated: true, category: .motion),
+        Entry(id: "noise", title: "필름 그레인", detail: "잔잔한 필름 입자가 생겨요", icon: "circle.grid.3x3.fill", animated: true, category: .film),
+        Entry(id: "retro", title: "레트로 DV", detail: "낮은 해상도의 옛 비디오 느낌", icon: "tv", animated: true, category: .film),
+        Entry(id: "vhs", title: "VHS", detail: "비디오테이프 노이즈와 줄무늬", icon: "film", animated: true, category: .film),
+        Entry(id: "vignette", title: "비네트", detail: "가장자리를 어둡게 강조해요", icon: "circle.dashed", animated: false, category: .film),
+        Entry(id: "sepia", title: "세피아", detail: "오래된 사진 같은 갈색 톤", icon: "circle.lefthalf.filled", animated: false, category: .film),
+        Entry(id: "mono", title: "흑백", detail: "색을 빼고 흑백으로 표현해요", icon: "circle.lefthalf.filled", animated: false, category: .film),
+        Entry(id: "noir", title: "느와르", detail: "강한 대비의 드라마틱한 흑백", icon: "circle.lefthalf.filled", animated: false, category: .film),
+        Entry(id: "fade", title: "바랜 필름", detail: "색이 부드럽게 바랜 필름 톤", icon: "circle.lefthalf.filled", animated: false, category: .film),
+        Entry(id: "film_dust", title: "필름 먼지", detail: "작은 필름 먼지가 나타나요", icon: "sparkles", animated: true, category: .film),
+        Entry(id: "film_scratches", title: "필름 스크래치", detail: "먼지와 세로 긁힘이 지나가요", icon: "line.3.horizontal", animated: true, category: .film),
+        Entry(id: "super8", title: "슈퍼 8mm", detail: "빈티지 8mm 필름 질감", icon: "film", animated: true, category: .film),
+        Entry(id: "washed_90s", title: "90년대 필름", detail: "빛바랜 90년대 사진의 색감", icon: "camera", animated: false, category: .film),
+        Entry(id: "matte_film", title: "매트 필름", detail: "낮은 대비의 무광 필름 느낌", icon: "camera.aperture", animated: false, category: .film),
+        Entry(id: "film_burn", title: "필름 번", detail: "필름이 타는 듯 붉은 빛이 번져요", icon: "flame.fill", animated: true, category: .film),
+        Entry(id: "dream", title: "드리미", detail: "부드럽고 몽환적인 빛 번짐", icon: "cloud.moon.fill", animated: false, category: .light),
+        Entry(id: "bloom", title: "빛 번짐", detail: "밝은 부분이 넓게 빛나요", icon: "sparkles", animated: false, category: .light),
+        Entry(id: "light_leak", title: "라이트 리크", detail: "가장자리로 붉은 빛이 스며들어요", icon: "sun.horizon.fill", animated: true, category: .light),
+        Entry(id: "golden_flare", title: "골든 플레어", detail: "따뜻한 황금빛 렌즈 플레어", icon: "sun.max.fill", animated: true, category: .light),
+        Entry(id: "blue_flare", title: "블루 플레어", detail: "차갑고 푸른 빛이 번져요", icon: "sun.max", animated: true, category: .light),
+        Entry(id: "soft_spotlight", title: "스포트라이트", detail: "움직이는 조명으로 한곳을 밝혀요", icon: "flashlight.on.fill", animated: true, category: .light),
+        Entry(id: "rainbow_leak", title: "무지개 빛", detail: "무지개빛이 여러 색으로 번져요", icon: "rainbow", animated: true, category: .light),
+        Entry(id: "neon_glow", title: "네온 글로우", detail: "강한 색감과 네온처럼 빛나는 광원", icon: "sparkle", animated: true, category: .light),
+        Entry(id: "soft_halo", title: "소프트 헤일로", detail: "가운데에 은은한 후광이 생겨요", icon: "circle.circle", animated: false, category: .light),
+        Entry(id: "duotone_light", title: "투톤 조명", detail: "분홍빛과 푸른빛이 양쪽을 비춰요", icon: "lightbulb.fill", animated: true, category: .light),
+        Entry(id: "light_sweep", title: "빛 스윕", detail: "빛이 화면을 가로질러 지나가요", icon: "arrow.right", animated: true, category: .light),
+        Entry(id: "prism_light", title: "프리즘 빛", detail: "빛이 색으로 분리되는 느낌", icon: "triangle", animated: true, category: .light),
+        Entry(id: "warm", title: "따뜻한 빛", detail: "따뜻한 주황빛 분위기", icon: "sun.max.fill", animated: false, category: .color),
+        Entry(id: "cool", title: "차가운 빛", detail: "차갑고 시원한 색상 분위기", icon: "snowflake", animated: false, category: .color),
+        Entry(id: "vivid", title: "선명한 색감", detail: "색이 선명하고 생생해져요", icon: "paintpalette.fill", animated: false, category: .color),
+        Entry(id: "teal_orange", title: "시네마틱 청록·주황", detail: "청록·주황으로 영화 같은 색감", icon: "film", animated: false, category: .color),
+        Entry(id: "pastel", title: "파스텔", detail: "부드럽고 밝은 파스텔 색조", icon: "paintbrush", animated: false, category: .color),
+        Entry(id: "sakura", title: "벚꽃 핑크", detail: "은은한 분홍빛의 벚꽃 색감", icon: "heart", animated: false, category: .color),
+        Entry(id: "ocean", title: "오션 블루", detail: "푸른 바다처럼 시원한 색감", icon: "drop.fill", animated: false, category: .color),
+        Entry(id: "earth", title: "어스 톤", detail: "자연스럽고 차분한 흙빛 톤", icon: "leaf.fill", animated: false, category: .color),
+        Entry(id: "moonlight", title: "달빛", detail: "달빛처럼 푸르고 어두운 색조", icon: "moon.stars.fill", animated: false, category: .color),
+        Entry(id: "golden_hour", title: "골든 아워", detail: "해 질 녘 따뜻한 황금빛", icon: "sunset.fill", animated: false, category: .color),
+        Entry(id: "lavender", title: "라벤더", detail: "은은한 보랏빛의 감성 색감", icon: "moon", animated: false, category: .color),
+        Entry(id: "high_contrast", title: "하이 콘트라스트", detail: "밝은 곳과 어두운 곳의 대비 강화", icon: "circle.lefthalf.filled", animated: false, category: .color),
+        Entry(id: "hue_cycle", title: "컬러 사이클", detail: "색상이 계속 순환하며 변해요", icon: "paintpalette", animated: true, category: .color),
+        Entry(id: "swirl", title: "회오리 왜곡", detail: "중심이 회오리처럼 비틀려요", icon: "hurricane", animated: true, category: .distortion),
+        Entry(id: "crystal", title: "크리스털", detail: "크리스털 조각처럼 분할돼요", icon: "diamond.fill", animated: false, category: .distortion),
+        Entry(id: "fisheye", title: "어안 렌즈", detail: "어안렌즈처럼 중앙이 볼록해져요", icon: "eye", animated: false, category: .distortion),
+        Entry(id: "pinch", title: "핀치 왜곡", detail: "중앙이 안쪽으로 오목하게 왜곡돼요", icon: "arrow.down.right.and.arrow.up.left", animated: false, category: .distortion),
+        Entry(id: "ripple", title: "물결 왜곡", detail: "물결처럼 화면이 출렁여요", icon: "water.waves", animated: true, category: .distortion),
+        Entry(id: "vortex", title: "소용돌이", detail: "소용돌이처럼 화면이 돌아가요", icon: "tornado", animated: true, category: .distortion),
+        Entry(id: "torus", title: "링 렌즈", detail: "고리 모양 렌즈처럼 굴절돼요", icon: "circle.circle", animated: false, category: .distortion),
+        Entry(id: "stretch_h", title: "가로 늘림", detail: "화면이 가로로 늘어나요", icon: "arrow.left.and.right", animated: false, category: .distortion),
+        Entry(id: "stretch_v", title: "세로 늘림", detail: "화면이 세로로 늘어나요", icon: "arrow.up.and.down", animated: false, category: .distortion),
+        Entry(id: "circular_wrap", title: "원형 왜곡", detail: "원형을 따라 화면을 말아줘요", icon: "circle", animated: false, category: .distortion),
+        Entry(id: "glass_blocks", title: "유리 블록", detail: "사각 유리 블록처럼 보이게 해요", icon: "square.grid.3x3", animated: false, category: .distortion),
+        Entry(id: "hex_glass", title: "육각 유리", detail: "육각형 조각으로 표현해요", icon: "hexagon", animated: false, category: .distortion),
+        Entry(id: "wobble", title: "젤리 렌즈", detail: "젤리처럼 화면이 출렁여요", icon: "waveform.path", animated: true, category: .distortion),
+        Entry(id: "blur", title: "소프트 블러", detail: "화면 전체를 부드럽게 흐려요", icon: "aqi.medium", animated: false, category: .blur),
+        Entry(id: "motion_blur", title: "모션 블러", detail: "가로로 움직이는 듯한 잔상", icon: "wind", animated: false, category: .blur),
+        Entry(id: "zoom_blur", title: "줌 블러", detail: "중앙에서 퍼져나가는 확대 잔상", icon: "scope", animated: false, category: .blur),
+        Entry(id: "vertical_blur", title: "세로 블러", detail: "세로 방향으로 길게 흐려요", icon: "arrow.up.and.down", animated: false, category: .blur),
+        Entry(id: "diagonal_blur", title: "사선 블러", detail: "대각선 방향으로 잔상이 생겨요", icon: "arrow.up.right", animated: false, category: .blur),
+        Entry(id: "disc_blur", title: "렌즈 블러", detail: "초점이 흐려진 렌즈 느낌", icon: "circle.dotted", animated: false, category: .blur),
+        Entry(id: "soft_focus", title: "소프트 포커스", detail: "안개처럼 부드러운 초점", icon: "camera.aperture", animated: false, category: .blur),
+        Entry(id: "tilt_shift", title: "미니어처", detail: "일부분에만 초점을 맞춰요", icon: "camera.viewfinder", animated: false, category: .blur),
+        Entry(id: "radial_focus", title: "중앙 포커스", detail: "중앙은 선명하고 주변은 흐려요", icon: "scope", animated: false, category: .blur),
+        Entry(id: "blur_pulse", title: "블러 펄스", detail: "흐려졌다 선명해지기를 반복해요", icon: "waveform.path", animated: true, category: .blur),
+        Entry(id: "glitch", title: "글리치", detail: "디지털 오류처럼 순간 화면이 깨져요", icon: "waveform.path.ecg", animated: true, category: .digital),
+        Entry(id: "rgb_split", title: "RGB 분리", detail: "빨강과 청록의 색 채널이 어긋나요", icon: "square.on.square", animated: false, category: .digital),
+        Entry(id: "mosaic", title: "모자이크", detail: "큰 픽셀로 화면을 분할해요", icon: "square.grid.3x3.fill", animated: false, category: .digital),
+        Entry(id: "scanlines", title: "스캔라인", detail: "오래된 모니터 같은 가는 줄무늬", icon: "line.3.horizontal", animated: true, category: .digital),
+        Entry(id: "crt_green", title: "그린 CRT", detail: "녹색 CRT 모니터의 색감과 줄무늬", icon: "tv", animated: true, category: .digital),
+        Entry(id: "pixel_wave", title: "픽셀 웨이브", detail: "픽셀 크기가 리듬감 있게 변해요", icon: "square.grid.3x3", animated: true, category: .digital),
+        Entry(id: "rgb_wave", title: "RGB 웨이브", detail: "색 채널 간격이 움직이며 변해요", icon: "waveform", animated: true, category: .digital),
+        Entry(id: "signal_shift", title: "시그널 밀림", detail: "가로 띠가 어긋나며 신호가 밀려요", icon: "rectangle.split.3x1", animated: true, category: .digital),
+        Entry(id: "datamosh_style", title: "데이터 블록", detail: "디지털 블록이 불규칙하게 밀려요", icon: "square.stack", animated: true, category: .digital),
+        Entry(id: "pixel_sort_style", title: "스트립 글리치", detail: "얇은 영상 조각이 옆으로 밀려요", icon: "rectangle.split.3x1", animated: true, category: .digital),
+        Entry(id: "digital_grid", title: "디지털 그리드", detail: "디지털 격자 무늬가 나타나요", icon: "grid", animated: false, category: .digital),
+        Entry(id: "blueprint_screen", title: "블루프린트 스크린", detail: "푸른 설계도 같은 화면과 줄무늬", icon: "square.grid.3x3", animated: false, category: .digital),
+        Entry(id: "invert", title: "네거티브", detail: "원본 색을 반전해 네거티브로 표현", icon: "circle.righthalf.filled", animated: false, category: .art),
+        Entry(id: "poster", title: "포스터", detail: "색의 단계를 줄여 포스터처럼 표현", icon: "rectangle.on.rectangle", animated: false, category: .art),
+        Entry(id: "comic", title: "코믹", detail: "만화처럼 윤곽과 색을 강조해요", icon: "bubble.left.fill", animated: false, category: .art),
+        Entry(id: "edges", title: "윤곽선", detail: "윤곽선을 밝게 강조해요", icon: "rectangle.dashed", animated: false, category: .art),
+        Entry(id: "ink", title: "잉크 드로잉", detail: "흰 종이 위의 검은 잉크 선", icon: "pencil.tip", animated: false, category: .art),
+        Entry(id: "pencil", title: "연필 스케치", detail: "연필로 그린 듯한 흑백 스케치", icon: "pencil", animated: false, category: .art),
+        Entry(id: "halftone", title: "하프톤", detail: "인쇄물 같은 컬러 점무늬", icon: "circle.grid.3x3.fill", animated: false, category: .art),
+        Entry(id: "pointillism", title: "점묘화", detail: "작은 점으로 그린 그림 느낌", icon: "circle.dotted", animated: false, category: .art),
+        Entry(id: "woodcut", title: "판화", detail: "판화처럼 빗금과 명암을 표현", icon: "line.3.horizontal", animated: false, category: .art),
+        Entry(id: "pop_art", title: "팝 아트", detail: "선명하고 단순화된 팝 아트", icon: "paintpalette.fill", animated: false, category: .art),
+        Entry(id: "mirror", title: "좌우 반전", detail: "화면이 좌우로 뒤집혀요", icon: "arrow.left.and.right", animated: false, category: .mirror),
+        Entry(id: "mirror_vertical", title: "상하 반전", detail: "화면이 상하로 뒤집혀요", icon: "arrow.up.and.down", animated: false, category: .mirror),
+        Entry(id: "mirror_left", title: "왼쪽 대칭", detail: "왼쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.2x1", animated: false, category: .mirror),
+        Entry(id: "mirror_right", title: "오른쪽 대칭", detail: "오른쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.2x1", animated: false, category: .mirror),
+        Entry(id: "mirror_top", title: "위쪽 대칭", detail: "위쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.1x2", animated: false, category: .mirror),
+        Entry(id: "mirror_bottom", title: "아래쪽 대칭", detail: "아래쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.1x2", animated: false, category: .mirror),
+        Entry(id: "split_two", title: "2분할", detail: "동일한 영상이 나란히 두 개로", icon: "rectangle.split.2x1", animated: false, category: .mirror),
+        Entry(id: "split_four", title: "4분할", detail: "동일한 영상이 네 칸으로 반복돼요", icon: "square.split.2x2", animated: false, category: .mirror),
+        Entry(id: "kaleidoscope", title: "만화경", detail: "회전하는 대칭 만화경", icon: "hexagon", animated: true, category: .mirror),
+        Entry(id: "triangle_tile", title: "삼각 타일", detail: "삼각형 패턴이 반복되며 돌아요", icon: "triangle", animated: true, category: .mirror),
+        Entry(id: "cinema_bars", title: "시네마 와이드", detail: "상하 검은 띠로 와이드 영화 느낌", icon: "rectangle", animated: false, category: .frame),
+        Entry(id: "white_border", title: "화이트 프레임", detail: "깔끔한 흰색 테두리", icon: "rectangle", animated: false, category: .frame),
+        Entry(id: "black_border", title: "블랙 프레임", detail: "깔끔한 검은색 테두리", icon: "rectangle", animated: false, category: .frame),
+        Entry(id: "film_frame", title: "필름 테두리", detail: "필름 구멍이 있는 빈티지 테두리", icon: "film", animated: false, category: .frame),
+        Entry(id: "viewfinder", title: "뷰파인더", detail: "카메라 촬영 가이드 표시", icon: "camera.viewfinder", animated: false, category: .frame),
+        Entry(id: "letterbox_pulse", title: "움직이는 레터박스", detail: "상하 검은 띠의 두께가 변해요", icon: "rectangle.split.1x2", animated: true, category: .frame),
+        Entry(id: "confetti", title: "컬러 컨페티", detail: "화려한 색종이가 흩날려요", icon: "party.popper", animated: true, category: .frame),
+        Entry(id: "snow_overlay", title: "눈 내리는 날", detail: "눈송이가 천천히 내려요", icon: "snowflake", animated: true, category: .frame),
+        Entry(id: "rain_overlay", title: "빗줄기", detail: "화면에 빗줄기가 내려요", icon: "cloud.rain", animated: true, category: .frame),
+        Entry(id: "floating_bokeh", title: "보케 파티클", detail: "빛나는 원형 입자가 떠다녀요", icon: "circle.hexagongrid.fill", animated: true, category: .frame),
+        Entry(id: "sparkle_overlay", title: "반짝이는 별", detail: "작은 별빛이 화면에서 반짝여요", icon: "sparkles", animated: true, category: .frame),
+    ]
+
+    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
+    static let popularIDs = ["glitch", "shake", "pulse_zoom", "vhs", "bloom", "rgb_split", "dream", "motion_blur",
+                             "noise", "light_leak", "teal_orange", "impact_zoom", "kaleidoscope", "floating_bokeh", "cinema_bars"]
+    static let categories = ["인기", "전체"] + Category.allCases.map(\.rawValue)
+
+    static func entries(in category: String, search: String = "") -> [Entry] {
+        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
+        if !query.isEmpty {
+            // 검색은 카테고리와 무관하게 이름, 영문 ID, 카테고리를 모두 대상으로 합니다.
+            return entries.filter {
+                $0.title.localizedStandardContains(query) || $0.id.replacingOccurrences(of: "_", with: " ").localizedStandardContains(query)
+                || $0.id.localizedStandardContains(query) || $0.category.rawValue.localizedStandardContains(query)
+            }
+        }
+        if category == "인기" { return popularIDs.compactMap { byID[$0] } }
+        if category == "전체" { return entries }
+        return entries.filter { $0.category.rawValue == category }
+    }
+}
+
 struct ClipEffect: Identifiable, Codable, Equatable {
     var id = UUID()
     var kind: String
diff --git a/ios/VideoEditApp/Views/EditorView.swift b/ios/VideoEditApp/Views/EditorView.swift
index d1e8ef8614b4d5ce16be635bdc4dd79492264c9e..ce89bf4a83e19bd07eb56f1470389318c176b619 100644
--- a/ios/VideoEditApp/Views/EditorView.swift
+++ b/ios/VideoEditApp/Views/EditorView.swift
@@ -1086,6 +1086,119 @@ private struct AudioSpeedSettings: View {
     }
 }
 
+// 화면에서 실제로 보이는 셀만 샘플 렌더링 및 반복 재생을 요청합니다.
+private struct EffectSampleThumbnail: View {
+    static let viewport = "videoEffectSampleViewport"
+    let entry: VideoEffectCatalog.Entry
+    let viewportHeight: CGFloat
+    let autoplay: Bool
+    let renderAllowed: Bool
+    let tint: Color
+
+    @Environment(\.accessibilityReduceMotion) private var reduceMotion
+    @State private var isVisible = false
+    @State private var poster: CGImage?
+    @State private var loop: VideoEffectSampleCache.Preview?
+    @State private var failed = false
+
+    private var requestMode: Int {
+        guard isVisible, renderAllowed else { return 0 }
+        return entry.animated && autoplay && !reduceMotion ? 2 : 1
+    }
+
+    var body: some View {
+        ZStack {
+            RoundedRectangle(cornerRadius: 9).fill(AppTheme.surface)
+            if requestMode == 2, let loop {
+                TimelineView(.animation(minimumInterval: loop.interval, paused: !isVisible)) { tick in
+                    if let frame = loop.frame(at: tick.date) {
+                        sampleImage(frame)
+                    } else if let poster {
+                        sampleImage(poster)
+                    }
+                }
+            } else if let poster {
+                sampleImage(poster)
+            } else {
+                VStack(spacing: 4) {
+                    Image(systemName: failed ? "film" : "film.stack")
+                        .font(.system(size: 19, weight: .medium)).foregroundStyle(tint)
+                    Text(failed ? "미리보기 없음" : "샘플 준비 중").font(.system(size: 9))
+                        .foregroundStyle(AppTheme.secondaryText)
+                }
+            }
+        }
+        .frame(width: 124, height: 70)
+        .clipShape(RoundedRectangle(cornerRadius: 9))
+        .overlay(alignment: .bottomTrailing) {
+            if entry.animated {
+                Image(systemName: requestMode == 2 && loop != nil ? "repeat" : "play.fill")
+                    .font(.system(size: 9, weight: .semibold))
+                    .foregroundStyle(.white)
+                    .padding(5)
+                    .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 5))
+                    .padding(4)
+            }
+        }
+        .background {
+            GeometryReader { proxy in
+                let frame = proxy.frame(in: .named(Self.viewport))
+                Color.clear
+                    .onAppear { updateVisibility(frame) }
+                    .onChange(of: frame) { _, rect in updateVisibility(rect) }
+                    .onChange(of: viewportHeight) { _, _ in updateVisibility(frame) }
+            }
+        }
+        .task(id: requestMode) {
+            let mode = requestMode
+            guard mode > 0 else { return }
+            failed = false
+            do {
+                let still = try await VideoEffectSampleCache.shared.preview(kind: entry.id, animated: false)
+                try Task.checkCancellation()
+                poster = still.frames.first
+                if mode == 2 {
+                    let animated = try await VideoEffectSampleCache.shared.preview(kind: entry.id, animated: true)
+                    try Task.checkCancellation()
+                    loop = animated
+                }
+            } catch is CancellationError {
+                // 카테고리 전환, 스크롤, 메인 영상 재생에 따라 자동 취소됩니다.
+            } catch {
+                guard !Task.isCancelled else { return }
+                failed = true
+            }
+        }
+        .onChange(of: requestMode) { _, mode in
+            if mode != 2 { loop = nil }
+        }
+        .onDisappear {
+            isVisible = false
+            // LazyVStack이 이전 셀을 유지하더라도 프레임은 공유 캐시에서만 소유하도록 합니다.
+            poster = nil
+            loop = nil
+        }
+        .accessibilityHidden(true)
+    }
+
+    private func updateVisibility(_ frame: CGRect) {
+        let overlap = min(frame.maxY, viewportHeight) - max(frame.minY, 0)
+        let visible = viewportHeight > 0 && overlap > 8
+        if isVisible != visible {
+            isVisible = visible
+            if !visible { loop = nil; poster = nil }
+        }
+    }
+
+    private func sampleImage(_ image: CGImage) -> some View {
+        Image(decorative: image, scale: 1, orientation: .up)
+            .resizable()
+            .scaledToFill()
+            .frame(width: 124, height: 70)
+            .clipped()
+    }
+}
+
 struct EditorView: View {
     @EnvironmentObject private var library: ProjectLibrary
     @Environment(\.dismiss) private var dismiss
@@ -1185,10 +1298,14 @@ struct EditorView: View {
     @State private var effectSelectedID: UUID?
     @State private var effectBrowseID: UUID?
     @State private var effectCategory = "인기"
+    @State private var effectSearchActive = false
+    @State private var effectSearch = ""
+    @FocusState private var effectSearchFocused: Bool
     @State private var effectAppliedTab = false
     @State private var effectEditError: String?
     @State private var effectReturnPosition: (time: Double, offset: Double)?
     @State private var effectRefreshTask: Task<Void, Never>?
+    @AppStorage("fxSampleAutoplay") private var fxSampleAutoplay = true
     @AppStorage("fxPortraitPanelFraction") private var fxPortraitPanelFraction = 0.65
     @AppStorage("fxLandscapePanelFraction") private var fxLandscapePanelFraction = 0.65
     @GestureState private var fxResizeTranslation: CGFloat = 0
@@ -3612,57 +3729,38 @@ struct EditorView: View {
 
     // MARK: - 영상 효과 스튜디오
 
-    private var fxCategories: [String] { ["인기", "움직임", "필름", "빛과 색상", "왜곡", "블러"] }
+    private var fxCategories: [String] { VideoEffectCatalog.categories }
 
-    private func fxKinds(in category: String) -> [String] {
-        switch category {
-        case "인기": return ["glitch", "shake", "pulse_zoom", "vhs", "bloom", "rgb_split", "dream", "motion_blur", "noise"]
-        case "빛과 색상": return videoEffects("색상과 빛")
-        case "왜곡": return ["glitch", "rgb_split", "swirl", "mosaic", "crystal", "comic", "edges", "mirror"]
-        case "블러": return ["blur", "motion_blur"]
-        default: return videoEffects(category)
-        }
+    private var visibleEffectKinds: [String] {
+        VideoEffectCatalog.entries(in: effectSearchActive ? "전체" : effectCategory,
+                                   search: effectSearchActive ? effectSearch : "").map(\.id)
     }
 
     private func fxIcon(_ kind: String) -> String {
-        switch kind {
-        case "zoom_in": return "plus.magnifyingglass"
-        case "zoom_out": return "minus.magnifyingglass"
-        case "pulse_zoom": return "waveform.path"
-        case "shake": return "camera.viewfinder"
-        case "flash", "flicker": return "bolt.fill"
-        case "beat": return "waveform"
-        case "noise": return "circle.grid.3x3.fill"
-        case "retro": return "tv"
-        case "vhs": return "film"
-        case "vignette": return "circle.dashed"
-        case "sepia", "mono", "noir", "fade": return "circle.lefthalf.filled"
-        case "warm": return "sun.max.fill"
-        case "cool": return "snowflake"
-        case "vivid": return "paintpalette.fill"
-        case "dream": return "cloud.moon.fill"
-        case "bloom": return "sparkles"
-        case "invert": return "circle.righthalf.filled"
-        case "poster": return "rectangle.on.rectangle"
-        case "glitch": return "waveform.path.ecg"
-        case "rgb_split": return "square.on.square"
-        case "swirl": return "hurricane"
-        case "mosaic": return "square.grid.3x3.fill"
-        case "blur": return "aqi.medium"
-        case "motion_blur": return "wind"
-        case "crystal": return "diamond.fill"
-        case "comic": return "bubble.left.fill"
-        case "edges": return "rectangle.dashed"
-        case "mirror": return "arrow.left.and.right"
-        default: return "sparkles"
-        }
+        guard let icon = VideoEffectCatalog.byID[kind]?.icon, UIImage(systemName: icon) != nil else { return "sparkles" }
+        return icon
     }
 
     private func fxTint(_ kind: String) -> Color {
-        if videoEffects("움직임").contains(kind) { return Color(red: 0.37, green: 0.64, blue: 1) }
-        if videoEffects("필름").contains(kind) { return Color(red: 0.96, green: 0.63, blue: 0.40) }
-        if videoEffects("색상과 빛").contains(kind) { return Color(red: 0.94, green: 0.54, blue: 0.72) }
-        return Color(red: 0.48, green: 0.81, blue: 0.86)
+        switch VideoEffectCatalog.byID[kind]?.category {
+        case .motion: return Color(red: 0.37, green: 0.64, blue: 1)
+        case .film: return Color(red: 0.96, green: 0.63, blue: 0.40)
+        case .light: return Color(red: 0.98, green: 0.77, blue: 0.39)
+        case .color: return Color(red: 0.94, green: 0.54, blue: 0.72)
+        case .distortion: return Color(red: 0.69, green: 0.53, blue: 0.98)
+        case .blur: return Color(red: 0.48, green: 0.81, blue: 0.86)
+        case .digital: return Color(red: 0.38, green: 0.89, blue: 0.68)
+        case .art: return Color(red: 0.98, green: 0.54, blue: 0.45)
+        case .mirror: return Color(red: 0.51, green: 0.69, blue: 0.99)
+        case .frame: return Color(red: 0.76, green: 0.83, blue: 0.52)
+        case nil: return AppTheme.accent
+        }
+    }
+
+    private func resetEffectSearch() {
+        effectSearchFocused = false
+        effectSearchActive = false
+        effectSearch = ""
     }
 
     private func beginEffectMode() {
@@ -3679,6 +3777,7 @@ struct EditorView: View {
         effectSelectedID = draft.effects.first?.id
         effectBrowseID = nil
         effectCategory = "인기"
+        resetEffectSearch()
         effectAppliedTab = !draft.effects.isEmpty
         let start = clipStart(clip)
         if playhead < start || playhead >= start + clip.duration {
@@ -3703,6 +3802,7 @@ struct EditorView: View {
             project.clips[index] = draft.renderedClip()
             persist()
         }
+        resetEffectSearch()
         effectDraft = nil
         effectSelectedID = nil
         effectBrowseID = nil
@@ -3743,6 +3843,7 @@ struct EditorView: View {
 
     private func chooseEffect(_ kind: String) {
         guard var draft = effectDraft else { return }
+        effectSearchFocused = false
         if let browsing = effectBrowseID, draft.effect(browsing)?.kind == kind {
             moveEffectPreviewIntoRange()
             seek(to: playhead)
@@ -3758,6 +3859,7 @@ struct EditorView: View {
     }
 
     private func showAppliedEffects() {
+        resetEffectSearch()
         effectBrowseID = nil
         effectAppliedTab = true
     }
@@ -3945,12 +4047,27 @@ struct EditorView: View {
                 }
             } else {
                 effectCategoryBar
-                ScrollView {
-                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
-                        ForEach(fxKinds(in: effectCategory), id: \.self) { kind in
-                            effectCard(kind)
-                        }
-                    }.padding(12)
+                effectSampleHeader
+                GeometryReader { viewport in
+                    ScrollView {
+                        LazyVStack(spacing: 7) {
+                            ForEach(visibleEffectKinds, id: \.self) { kind in
+                                if let entry = VideoEffectCatalog.byID[kind] {
+                                    effectRow(entry, viewportHeight: viewport.size.height)
+                                }
+                            }
+                            if visibleEffectKinds.isEmpty {
+                                VStack(spacing: 8) {
+                                    Image(systemName: "magnifyingglass").font(.system(size: 25))
+                                    Text("검색 결과가 없어요").font(.system(size: 13, weight: .semibold))
+                                    Text("다른 효과 이름을 검색해 보세요.").font(.system(size: 11))
+                                }.foregroundStyle(AppTheme.secondaryText)
+                                    .frame(maxWidth: .infinity).padding(.vertical, 24)
+                            }
+                        }.padding(.horizontal, 12).padding(.vertical, 7)
+                    }
+                    .coordinateSpace(name: EffectSampleThumbnail.viewport)
+                    .scrollDismissesKeyboard(.interactively)
                 }
                 effectBrowseFooter
             }
@@ -3973,43 +4090,118 @@ struct EditorView: View {
     }
 
     private var effectCategoryBar: some View {
-        ScrollView(.horizontal, showsIndicators: false) {
-            HStack(spacing: 6) {
-                ForEach(fxCategories, id: \.self) { category in
-                    Button { effectCategory = category } label: {
-                        Text(category).font(.system(size: 12, weight: effectCategory == category ? .semibold : .medium))
-                            .padding(.horizontal, 13).frame(minHeight: 34)
-                            .foregroundStyle(effectCategory == category ? AppTheme.accentForeground : AppTheme.secondaryText)
-                            .background(effectCategory == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
-                    }.buttonStyle(.plain).accessibilityAddTraits(effectCategory == category ? .isSelected : [])
-                }
-            }.padding(.horizontal, 12).padding(.bottom, 3)
-        }
-    }
-
-    private func effectCard(_ kind: String) -> some View {
-        let selected = effectBrowseID.flatMap { effectDraft?.effect($0)?.kind } == kind
-        let tint = fxTint(kind)
-        return Button { chooseEffect(kind) } label: {
-            VStack(spacing: 6) {
-                ZStack(alignment: .topTrailing) {
-                    RoundedRectangle(cornerRadius: 9)
-                        .fill(LinearGradient(colors: [tint.opacity(0.42), AppTheme.background], startPoint: .topLeading, endPoint: .bottomTrailing))
-                    Image(systemName: fxIcon(kind)).font(.system(size: 25, weight: .medium))
-                        .foregroundStyle(tint).frame(maxWidth: .infinity, maxHeight: .infinity)
-                    if selected {
-                        Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .semibold))
-                            .foregroundStyle(AppTheme.accent).padding(5)
+        HStack(spacing: 6) {
+            if effectSearchActive {
+                HStack(spacing: 8) {
+                    Image(systemName: "magnifyingglass").font(.system(size: 13))
+                    TextField("\(VideoEffectCatalog.entries.count)개 효과 검색", text: $effectSearch)
+                        .font(.system(size: 13))
+                        .focused($effectSearchFocused)
+                        .submitLabel(.search)
+                        .onSubmit { effectSearchFocused = false }
+                    if !effectSearch.isEmpty {
+                        Text("\(visibleEffectKinds.count)개").font(.system(size: 10, design: .monospaced))
+                        Button { effectSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
+                            .buttonStyle(.plain).accessibilityLabel("검색어 지우기")
                     }
-                }.frame(height: 58)
-                Text(effectTitle(kind)).font(.system(size: 11, weight: selected ? .bold : .medium))
-                    .lineLimit(1).foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
-            }.padding(6)
-                .frame(maxWidth: .infinity)
-                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
-                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText.opacity(0.16), lineWidth: selected ? 2 : 1) }
-        }.buttonStyle(.plain)
-            .accessibilityLabel(effectTitle(kind)).accessibilityAddTraits(selected ? .isSelected : [])
+                }.padding(.horizontal, 10).frame(height: 34)
+                    .foregroundStyle(AppTheme.secondaryText)
+                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
+                Button("닫기") { resetEffectSearch() }
+                    .font(.system(size: 12, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
+            } else {
+                ScrollView(.horizontal, showsIndicators: false) {
+                    HStack(spacing: 6) {
+                        ForEach(fxCategories, id: \.self) { category in
+                            Button { effectCategory = category } label: {
+                                Text(category == "전체" ? "전체 \(VideoEffectCatalog.entries.count)" : category)
+                                    .font(.system(size: 12, weight: effectCategory == category ? .semibold : .medium))
+                                    .padding(.horizontal, 13).frame(minHeight: 34)
+                                    .foregroundStyle(effectCategory == category ? AppTheme.accentForeground : AppTheme.secondaryText)
+                                    .background(effectCategory == category ? AppTheme.accent : AppTheme.elevated, in: Capsule())
+                            }.buttonStyle(.plain).accessibilityAddTraits(effectCategory == category ? .isSelected : [])
+                        }
+                    }
+                }
+                Button {
+                    effectSearchActive = true
+                    effectSearchFocused = true
+                } label: {
+                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
+                        .frame(width: 36, height: 34)
+                        .foregroundStyle(AppTheme.primaryText)
+                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
+                }.buttonStyle(.plain).accessibilityLabel("영상 효과 검색")
+            }
+        }.padding(.horizontal, 12).padding(.bottom, 3)
+    }
+
+    private var effectSampleHeader: some View {
+        HStack(spacing: 8) {
+            Label("공통 샘플 · 강도 100%", systemImage: "film")
+                .font(.system(size: 10, weight: .medium))
+                .foregroundStyle(AppTheme.secondaryText)
+            Spacer(minLength: 2)
+            Button {
+                fxSampleAutoplay.toggle()
+            } label: {
+                Label(fxSampleAutoplay ? "자동 재생" : "정지 미리보기",
+                      systemImage: fxSampleAutoplay ? "pause.circle" : "play.circle")
+                    .font(.system(size: 10, weight: .semibold))
+                    .foregroundStyle(fxSampleAutoplay ? AppTheme.accent : AppTheme.secondaryText)
+                    .padding(.vertical, 5)
+            }
+            .buttonStyle(.plain)
+            .accessibilityLabel(fxSampleAutoplay ? "샘플 자동 재생 끄기" : "샘플 자동 재생 켜기")
+        }
+        .padding(.horizontal, 14)
+    }
+
+    private func effectRow(_ entry: VideoEffectCatalog.Entry, viewportHeight: CGFloat) -> some View {
+        let selected = effectBrowseID.flatMap { effectDraft?.effect($0)?.kind } == entry.id
+        let tint = fxTint(entry.id)
+        return Button { chooseEffect(entry.id) } label: {
+            HStack(spacing: 10) {
+                EffectSampleThumbnail(entry: entry, viewportHeight: viewportHeight,
+                                      autoplay: fxSampleAutoplay,
+                                      renderAllowed: !wantsPlayback && !previewLoading && previewStillTask == nil
+                                          && scenePhase == .active && !showFullPreview,
+                                      tint: tint)
+                VStack(alignment: .leading, spacing: 4) {
+                    Text(entry.title)
+                        .font(.system(size: 13, weight: .semibold))
+                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
+                        .lineLimit(2)
+                    Text(entry.detail)
+                        .font(.system(size: 11))
+                        .foregroundStyle(AppTheme.secondaryText)
+                        .lineLimit(2)
+                        .fixedSize(horizontal: false, vertical: true)
+                    Label(entry.animated ? "움직이는 효과" : "정적 효과",
+                          systemImage: entry.animated ? "play.circle" : "photo")
+                        .font(.system(size: 9, weight: .medium))
+                        .foregroundStyle(tint)
+                        .lineLimit(1)
+                }
+                .frame(maxWidth: .infinity, alignment: .leading)
+                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
+                    .font(.system(size: selected ? 17 : 11, weight: .semibold))
+                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
+                    .frame(width: 18)
+            }
+            .padding(7)
+            .frame(maxWidth: .infinity, alignment: .leading)
+            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
+            .overlay {
+                RoundedRectangle(cornerRadius: 12).strokeBorder(
+                    selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 1.5 : 1)
+            }
+            .contentShape(RoundedRectangle(cornerRadius: 12))
+        }
+        .buttonStyle(.plain)
+        .accessibilityLabel(entry.title)
+        .accessibilityHint(entry.detail + " 탭하면 편집 영상에 적용됩니다.")
+        .accessibilityAddTraits(selected ? .isSelected : [])
     }
 
     private var effectBrowseFooter: some View {
@@ -4030,10 +4222,10 @@ struct EditorView: View {
                             .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                     }.buttonStyle(.plain).accessibilityLabel("다른 효과 추가")
                 }
-                Text("다른 카드를 탭하면 선택 중인 효과만 바뀝니다.")
+                Text("다른 효과를 탭하면 선택 중인 효과만 바뀝니다.")
                     .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
             } else {
-                Text("카드를 탭해 미리 적용하고, 움직이는 효과는 재생해서 확인하세요.")
+                Text("샘플을 탭하면 편집 중인 영상에 바로 적용됩니다.")
                     .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
             }
         }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.surface)
@@ -4111,7 +4303,8 @@ struct EditorView: View {
                 Button("종류 변경", systemImage: "arrow.triangle.2.circlepath") {
                     effectBrowseID = effect.id
                     effectSelectedID = effect.id
-                    effectCategory = fxCategories.first(where: { fxKinds(in: $0).contains(effect.kind) }) ?? "인기"
+                    resetEffectSearch()
+                    effectCategory = VideoEffectCatalog.byID[effect.kind]?.category.rawValue ?? "인기"
                     effectAppliedTab = false
                 }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain).foregroundStyle(AppTheme.accent)
             }
@@ -4189,17 +4382,8 @@ struct EditorView: View {
         }.tint(AppTheme.accent).padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
     }
 
-    private func videoEffects(_ category: String) -> [String] {
-        switch category {
-        case "움직임": return ["zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat"]
-        case "필름": return ["noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade"]
-        case "색상과 빛": return ["warm", "cool", "vivid", "dream", "bloom", "invert", "poster"]
-        default: return ["glitch", "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"]
-        }
-    }
-
     private func effectTitle(_ id: String) -> String {
-        ["vhs":"VHS", "rgb_split":"RGB 분리", "swirl":"회오리 왜곡", "zoom_in":"슬로 줌 인", "zoom_out":"슬로 줌 아웃", "pulse_zoom":"비트 줌", "shake":"흔들림", "flash":"플래시", "flicker":"필름 깜빡임", "beat":"비트 밝기", "noise":"필름 그레인", "retro":"레트로 DV", "vignette":"비네트", "sepia":"세피아", "mono":"흑백", "noir":"느와르", "fade":"바랜 필름", "warm":"따뜻한 빛", "cool":"차가운 빛", "vivid":"선명한 색감", "dream":"드리미", "bloom":"빛 번짐", "invert":"네거티브", "poster":"포스터", "glitch":"글리치", "mosaic":"모자이크", "blur":"소프트 블러", "motion_blur":"모션 블러", "crystal":"크리스털", "comic":"코믹", "edges":"윤곽선", "mirror":"좌우 반전"][id] ?? id
+        VideoEffectCatalog.byID[id]?.title ?? id
     }
 
     private func beginTextMode(_ existing: CanvasOverlay?) {
diff --git a/ios/VideoEditAppTests/ProjectModelTests.swift b/ios/VideoEditAppTests/ProjectModelTests.swift
index 7ecba98f4a0a0e28a38ca44d3393f082d6fb0db7..fd71ded0949788b5365dfbc2b8ef7cce8aac6781 100644
--- a/ios/VideoEditAppTests/ProjectModelTests.swift
+++ b/ios/VideoEditAppTests/ProjectModelTests.swift
@@ -2,6 +2,7 @@ import XCTest
 import UIKit
 import ImageIO
 import AVFoundation
+import CoreImage
 @testable import VideoEditApp
 
 final class ProjectModelTests: XCTestCase {
@@ -1188,6 +1189,152 @@ final class ProjectModelTests: XCTestCase {
         XCTAssertGreaterThan(frame.height, 0)
     }
 
+    func testVideoEffectSampleDescriptionsAreComplete() {
+        let entries = VideoEffectCatalog.entries
+        XCTAssertEqual(entries.count, 120)
+        XCTAssertEqual(Set(entries.map(\.detail)).count, entries.count)
+        XCTAssertTrue(entries.allSatisfy { !$0.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
+    }
+
+    @MainActor
+    func testBundledSampleUsesRealVideoAndSharedEffectRenderer() async throws {
+        let url = try XCTUnwrap(VideoEffectSampleCache.sampleURL)
+        let asset = AVURLAsset(url: url)
+        let duration = try await asset.load(.duration).seconds
+        XCTAssertEqual(duration, VideoEffectSampleCache.duration, accuracy: 0.05)
+        let videoTracks = try await asset.loadTracks(withMediaType: .video)
+        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
+        XCTAssertEqual(videoTracks.count, 1)
+        XCTAssertTrue(audioTracks.isEmpty)
+        let cache = VideoEffectSampleCache()
+        let original = try await cache.preview(kind: "none", animated: false)
+        let inverted = try await cache.preview(kind: "invert", animated: false)
+        let newEffect = try await cache.preview(kind: "white_border", animated: false)
+        XCTAssertEqual(original.frames.count, 1)
+        XCTAssertEqual(inverted.frames.count, 1)
+        XCTAssertEqual(newEffect.frames.count, 1)
+        func pixels(_ image: CGImage) throws -> Data {
+            try XCTUnwrap(image.dataProvider?.data) as Data
+        }
+        let input = try XCTUnwrap(original.frames.first)
+        XCTAssertEqual(input.width, 240)
+        XCTAssertEqual(input.height, 135)
+        XCTAssertNotEqual(try pixels(input), try pixels(XCTUnwrap(inverted.frames.first)))
+        XCTAssertNotEqual(try pixels(input), try pixels(XCTUnwrap(newEffect.frames.first)))
+
+        let loop = try await cache.preview(kind: "sway", animated: true)
+        XCTAssertEqual(loop.frames.count, VideoEffectSampleCache.frameCount)
+        XCTAssertEqual(loop.interval, 1 / VideoEffectSampleCache.fps, accuracy: 0.0001)
+        XCTAssertTrue(loop.frames.allSatisfy { $0.width == 240 && $0.height == 135 })
+        XCTAssertNotEqual(try pixels(XCTUnwrap(loop.frames.first)), try pixels(XCTUnwrap(loop.frames.last)))
+        XCTAssertNotNil(loop.frame(at: Date()))
+        let cached = try await cache.preview(kind: "sway", animated: true)
+        XCTAssertEqual(try pixels(XCTUnwrap(cached.frames.first)), try pixels(XCTUnwrap(loop.frames.first)))
+    }
+
+    func testExpandedVideoEffectCatalogKeepsOldIDsAndSearchesAcrossCategories() {
+        let entries = VideoEffectCatalog.entries
+        let legacy: Set<String> = [
+            "zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat",
+            "noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade",
+            "warm", "cool", "vivid", "dream", "bloom", "invert", "poster", "glitch",
+            "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"
+        ]
+        XCTAssertEqual(entries.count, 120)
+        XCTAssertEqual(Set(entries.map(\.id)).count, 120)
+        XCTAssertTrue(legacy.isSubset(of: Set(entries.map(\.id))))
+        XCTAssertEqual(VideoEffectCatalog.Category.allCases.count, 10)
+        XCTAssertEqual(VideoEffectCatalog.entries(in: "전체").count, 120)
+        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기").map(\.id), VideoEffectCatalog.popularIDs)
+        for category in VideoEffectCatalog.Category.allCases {
+            XCTAssertFalse(VideoEffectCatalog.entries(in: category.rawValue).isEmpty)
+        }
+        XCTAssertEqual(VideoEffectCatalog.entries(in: "필름", search: "컨페티").map(\.id), ["confetti"])
+        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기", search: "TEAL_ORANGE").map(\.id), ["teal_orange"])
+        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기", search: "  "), VideoEffectCatalog.entries(in: "인기"))
+        XCTAssertTrue(VideoEffectCatalog.entries(in: "전체", search: "no_such_effect").isEmpty)
+        XCTAssertTrue(entries.allSatisfy { !$0.title.isEmpty && !$0.icon.isEmpty })
+    }
+
+    @MainActor
+    func testNewVideoEffectsRenderDifferentNonemptyFramesAndKeepFrameSize() throws {
+        let legacy: Set<String> = [
+            "zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat",
+            "noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade",
+            "warm", "cool", "vivid", "dream", "bloom", "invert", "poster", "glitch",
+            "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"
+        ]
+        let added = VideoEffectCatalog.entries.filter { !legacy.contains($0.id) }
+        XCTAssertEqual(added.count, 88)
+        let context = CIContext(options: [.cacheIntermediates: false])
+        let space = CGColorSpaceCreateDeviceRGB()
+        let width = 240, height = 160
+        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
+        let input = UIGraphicsImageRenderer(size: bounds.size, format: UIGraphicsImageRendererFormat.default()).image { draw in
+            UIColor(red: 0.27, green: 0.39, blue: 0.55, alpha: 1).setFill()
+            draw.fill(bounds)
+            for (index, color) in [UIColor.red, .green, .blue, .orange, .purple, .yellow].enumerated() {
+                color.setFill()
+                draw.fill(CGRect(x: CGFloat(index * 33 + 5), y: CGFloat(9 + (index % 3) * 43), width: 28, height: 61))
+            }
+            UIColor.white.setFill()
+            draw.fill(CGRect(x: 32, y: 128, width: 110, height: 10))
+        }
+        let cg = try XCTUnwrap(input.cgImage)
+        let source = CIImage(cgImage: cg)
+            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / CGFloat(cg.width),
+                                                y: CGFloat(height) / CGFloat(cg.height)))
+            .cropped(to: bounds)
+
+        func pixels(_ frame: CIImage) -> [UInt8] {
+            var bytes = [UInt8](repeating: 0, count: width * height * 4)
+            bytes.withUnsafeMutableBytes { buffer in
+                if let ptr = buffer.baseAddress {
+                    context.render(frame, toBitmap: ptr, rowBytes: width * 4, bounds: bounds, format: .RGBA8, colorSpace: space)
+                }
+            }
+            return bytes
+        }
+        func changed(_ a: [UInt8], _ b: [UInt8]) -> Bool {
+            zip(a, b).contains { abs(Int($0.0) - Int($0.1)) > 4 }
+        }
+        let baseline = pixels(source)
+        for entry in added {
+            try autoreleasepool {
+                let first = try XCTUnwrap(VideoEffectRenderer.render(entry.id, image: source, time: 0.37, duration: 3),
+                                          "렌더러 누락: \(entry.id)")
+                XCTAssertEqual(first.extent, bounds, entry.id)
+                let result = pixels(first)
+                XCTAssertTrue(changed(result, baseline), "실제 프레임이 변경되어야 합니다: \(entry.id)")
+                XCTAssertTrue(stride(from: 0, to: result.count, by: 4).contains {
+                    result[$0] > 60 || result[$0 + 1] > 60 || result[$0 + 2] > 60
+                }, "프레임 전체가 검으면 안 됩니다: \(entry.id)")
+                XCTAssertTrue(stride(from: 3, to: result.count, by: 4).allSatisfy { result[$0] >= 250 },
+                              "불투명 원본의 알파를 보존해야 합니다: \(entry.id)")
+                if entry.animated {
+                    let later = try XCTUnwrap(VideoEffectRenderer.render(entry.id, image: source, time: 1.13, duration: 3))
+                    XCTAssertTrue(changed(result, pixels(later)), "동적 효과는 시간에 따라 변해야 합니다: \(entry.id)")
+                }
+            }
+        }
+    }
+
+    func testExpandedEffectsRemainCompatibleWithSavedProjectsAndDrafts() throws {
+        let clip = EditClip(fileName: "test.mov", sourceDuration: 4, end: 4)
+        var draft = VideoEffectDraft(clip: clip)
+        let first = draft.choose("light_leak")
+        draft.set(.intensity, value: 0.35, id: first)
+        draft.set(.start, value: 0.6, id: first)
+        _ = draft.choose("confetti")
+        let saved = draft.renderedClip()
+        let decoded = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(saved))
+        XCTAssertEqual(saved, decoded)
+        XCTAssertEqual(decoded.allEffects.map(\.kind), ["light_leak", "confetti"])
+        XCTAssertEqual(decoded.allEffects.first?.intensity, 0.35)
+        XCTAssertEqual(decoded.allEffects.first?.start, 0.6)
+        XCTAssertTrue(clip.allEffects.isEmpty)
+    }
+
     func testPreviewDecodeTimeDoesNotSeekPastLastAvailableFrame() {
         XCTAssertEqual(PreviewFrameTime.decodable(3, duration: 3, frameDuration: 1.0 / 30),
                        3 - 1.0 / 30, accuracy: 0.000001)
@@ -1216,6 +1363,9 @@ final class ProjectModelTests: XCTestCase {
         let id = draft.choose("invert")
         draft.set(.start, value: 1, id: id)
         draft.set(.end, value: 2, id: id)
+        let border = draft.choose("white_border")
+        draft.set(.start, value: 1, id: border)
+        draft.set(.end, value: 2, id: border)
         project.clips = [draft.renderedClip()]
         let result = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
         XCTAssertNotNil(result.videoComposition.customVideoCompositorClass)
@@ -1224,9 +1374,9 @@ final class ProjectModelTests: XCTestCase {
         generator.requestedTimeToleranceBefore = .zero
         generator.requestedTimeToleranceAfter = .zero
 
-        func centerRGB(_ frame: CGImage) throws -> [UInt8] {
-            let center = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(frame.width / 2),
-                                                                 y: CGFloat(frame.height / 2), width: 1, height: 1)))
+        func pixelRGB(_ frame: CGImage, x: Int? = nil, y: Int? = nil) throws -> [UInt8] {
+            let center = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(x ?? frame.width / 2),
+                                                                 y: CGFloat(y ?? frame.height / 2), width: 1, height: 1)))
             var rgba = [UInt8](repeating: 0, count: 4)
             let succeeded = rgba.withUnsafeMutableBytes { buffer -> Bool in
                 guard let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
@@ -1240,16 +1390,20 @@ final class ProjectModelTests: XCTestCase {
         }
 
         let (before, _) = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
-        let beforeRGB = try centerRGB(before)
+        let beforeRGB = try pixelRGB(before)
         XCTAssertGreaterThan(beforeRGB[0], 135, "원본 프레임이 검게 렌더링되면 안 됩니다")
         XCTAssertLessThan(beforeRGB[1], 110)
         let (inside, _) = try await generator.image(at: CMTime(seconds: 1.5, preferredTimescale: 600))
-        let insideRGB = try centerRGB(inside)
+        let insideRGB = try pixelRGB(inside)
         XCTAssertGreaterThan(insideRGB[1], 130, "반전 효과 적용 시 녹색/파랑 채널이 보여야 합니다")
         XCTAssertGreaterThan(insideRGB[2], 130)
         XCTAssertLessThan(insideRGB[0], 110)
+        let borderRGB = try pixelRGB(inside, x: inside.width / 2, y: 5)
+        XCTAssertGreaterThan(borderRGB[0], 180, "신규 테두리 효과가 합성 경로에도 적용되어야 합니다")
+        XCTAssertGreaterThan(borderRGB[1], 180)
+        XCTAssertGreaterThan(borderRGB[2], 180)
         let (after, _) = try await generator.image(at: CMTime(seconds: 2.5, preferredTimescale: 600))
-        let afterRGB = try centerRGB(after)
+        let afterRGB = try pixelRGB(after)
         XCTAssertGreaterThan(afterRGB[0], 135)
         XCTAssertLessThan(afterRGB[1], 110)
     }
'''

def git(root: Path, *args: str, data: bytes | None = None):
    return subprocess.run(["git", "-C", str(root), *args], input=data,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main() -> int:
    parser = argparse.ArgumentParser(description="iOS 영상 효과 120종 + 샘플 리스트 통합 패치")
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
                print("이미 원래 상태입니다." if args.reverse else "영상 효과 120종 + 샘플 리스트 통합 패치가 이미 적용되어 있습니다.")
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
        print("영상 효과 120종 + 샘플 리스트 통합 패치 복원 완료." if args.reverse else
              "영상 효과 120종 + 샘플 리스트 통합 패치 완료.")
        print("git status --short 로 변경 파일을 확인하세요.")
        return 0
    except OSError as error:
        print(f"실행 오류: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
