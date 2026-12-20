import AVFoundation
import CoreImage
import UIKit

// 신규 효과는 순수 프레임 함수로 구현합니다. 재생/정지 미리보기/내보내기가 같은 계산을 사용합니다.
enum VideoEffectRenderer {
    // 편집 영상과 라이브러리 샘플이 정확히 같은 효과/강도 계산을 공유합니다.
    static func apply(_ kind: String, image: CIImage, bounds: CGRect, time: Double,
                      duration: Double, intensity: Double = 1, timelineTime: Double? = nil,
                      camcorder: CamcorderVHSSettings? = nil) -> CIImage {
        guard !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull, time.isFinite,
              duration.isFinite, intensity.isFinite, intensity > 0 else { return image }
        let amount = min(1, intensity)
        let effectTime = max(0, time)
        let globalTime = timelineTime.flatMap { $0.isFinite ? $0 : nil } ?? effectTime
        let input = image.cropped(to: bounds)
        let output = renderLegacy(kind, image: input, bounds: bounds, effectTime: effectTime,
                                  duration: duration, timelineTime: globalTime)
            ?? render(kind, image: input, time: effectTime, duration: duration, camcorder: camcorder)
        guard let effected = output?.cropped(to: bounds), !effected.extent.isEmpty,
              !effected.extent.isNull else { return input }
        if amount < 1 {
            return input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: effected, kCIInputTimeKey: amount
            ]).cropped(to: bounds)
        }
        return effected
    }

    // 기존 32개 효과 역시 별도의 미리보기용 유사 효과를 만들지 않고 여기서 렌더링합니다.
    private static func renderLegacy(_ effect: String, image input: CIImage, bounds sourceBounds: CGRect,
                                     effectTime: Double, duration: Double, timelineTime time: Double) -> CIImage? {
        var image = input
        if ["noise", "retro", "vhs"].contains(effect),
           let grain = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let noise = grain
                .transformed(by: CGAffineTransform(translationX: floor(time * 30), y: 0))
                .cropped(to: sourceBounds).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: 0.12)])
            image = noise.composited(over: image)
            if effect == "vhs" {
                let stripes = CIFilter(name: "CIStripesGenerator", parameters: ["inputCenter": CIVector(x: 0, y: floor(time * 4)), "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.12), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputWidth": 2, "inputSharpness": 1])?.outputImage
                if let stripes { image = stripes.cropped(to: sourceBounds).composited(over: image) }
            }
            if effect == "retro" { image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(2,sourceBounds.width / 320)]).cropped(to: sourceBounds) }
        }
        if effect == "glitch", Int(time * 12) % 5 == 0 {
            image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
                .clampedToExtent().transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.015, y: 0)).cropped(to: sourceBounds)
        }
        if effect == "beat" {
            image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.55 * pow(max(0, cos(time * 4 * .pi)), 6)])
        }
        // 모든 효과는 원본 프레임을 보존하고 미리보기와 출력에서 같은 시점에 계산합니다.
        switch effect {
        case "mono": image = image.applyingFilter("CIPhotoEffectMono")
        case "noir": image = image.applyingFilter("CIPhotoEffectNoir")
        case "fade": image = image.applyingFilter("CIPhotoEffectFade")
        case "warm": image = image.applyingFilter("CIPhotoEffectTransfer")
        case "cool": image = image.applyingFilter("CIPhotoEffectProcess")
        case "sepia": image = image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.85])
        case "vignette": image = image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.4, kCIInputRadiusKey: max(sourceBounds.width, sourceBounds.height) * 0.7])
        case "vivid": image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.55, kCIInputContrastKey: 1.1])
        case "dream": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.015), kCIInputIntensityKey: 0.55])
        case "bloom": image = image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(2, sourceBounds.width * 0.02), kCIInputIntensityKey: 0.9])
        case "invert": image = image.applyingFilter("CIColorInvert")
        case "poster": image = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 5])
        case "mosaic": image = image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(8, sourceBounds.width / 45)])
        case "blur": image = image.clampedToExtent().applyingGaussianBlur(sigma: max(2, sourceBounds.width / 150))
        case "motion_blur": image = image.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: max(4, sourceBounds.width / 100), kCIInputAngleKey: 0])
        case "rgb_split":
            let red = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                .transformed(by: CGAffineTransform(translationX: sourceBounds.width * 0.012, y: 0)).cropped(to: sourceBounds)
            let cyan = image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0)])
            image = red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: cyan])
        case "swirl": image = image.applyingFilter("CITwirlDistortion", parameters: [kCIInputCenterKey: CIVector(x: sourceBounds.midX, y: sourceBounds.midY), kCIInputRadiusKey: min(sourceBounds.width, sourceBounds.height) * 0.45, kCIInputAngleKey: sin(effectTime * 2) * 2])
        case "crystal": image = image.applyingFilter("CICrystallize", parameters: [kCIInputRadiusKey: max(5, sourceBounds.width / 70)])
        case "comic": image = image.applyingFilter("CIComicEffect")
        case "edges": image = image.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.5])
        case "flash": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: pow(max(0, cos(effectTime * 2 * .pi)), 18) * 2])
        case "flicker": image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: sin(effectTime * 31) * 0.14 + sin(effectTime * 17) * 0.12])
        case "mirror":
            image = image.transformed(by: CGAffineTransform(translationX: sourceBounds.minX + sourceBounds.maxX, y: 0).scaledBy(x: -1, y: 1))
        case "zoom_in", "zoom_out", "pulse_zoom", "shake":
            let progress = min(1, effectTime / max(0.1, duration))
            let zoom = effect == "zoom_in" ? 1 + 0.2 * progress : effect == "zoom_out" ? 1.2 - 0.2 * progress : effect == "pulse_zoom" ? 1 + 0.08 * pow(max(0, cos(effectTime * 4 * .pi)), 6) : 1.04
            let dx = effect == "shake" ? sourceBounds.width * 0.012 * sin(effectTime * 37) : 0
            let dy = effect == "shake" ? sourceBounds.height * 0.012 * cos(effectTime * 29) : 0
            image = image.transformed(by: CGAffineTransform(translationX: -sourceBounds.midX, y: -sourceBounds.midY).scaledBy(x: zoom, y: zoom).translatedBy(x: sourceBounds.midX + dx, y: sourceBounds.midY + dy))
        case "noise", "retro", "vhs", "glitch", "beat": break
        default: return nil
        }
        return image.cropped(to: sourceBounds)
    }

    static func render(_ kind: String, image: CIImage, time: Double, duration: Double,
                       camcorder: CamcorderVHSSettings? = nil) -> CIImage? {
        let bounds = image.extent
        guard !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull, time.isFinite, duration.isFinite else { return nil }
        let frame = EffectFrame(image: image, time: CGFloat(max(0, time)))
        guard let output = frame.render(kind, duration: CGFloat(max(0.05, duration)), camcorder: camcorder) else { return nil }
        // 아트/타일/워프 필터가 일부 투명 픽셀을 만들더라도 원본 프레임으로 메웁니다.
        return output.cropped(to: bounds).composited(over: image).cropped(to: bounds)
    }

    private struct EffectFrame {
        let image: CIImage
        let time: CGFloat
        var b: CGRect { image.extent }
        var w: CGFloat { b.width }
        var h: CGFloat { b.height }
        var s: CGFloat { min(w, h) }
        var center: CIVector { CIVector(x: b.midX, y: b.midY) }

        // 지원되지 않는 필터/키는 강제 언래핑하거나 KVC로 전달하지 않습니다.
        private func filter(_ name: String, _ params: [String: Any] = [:],
                            input: CIImage? = nil, clamp: Bool = false) -> CIImage {
            let source = input ?? image
            guard let effect = CIFilter(name: name), effect.inputKeys.contains(kCIInputImageKey),
                  params.keys.allSatisfy({ effect.inputKeys.contains($0) }) else { return source }
            effect.setValue(clamp ? source.clampedToExtent() : source, forKey: kCIInputImageKey)
            for (key, value) in params { effect.setValue(value, forKey: key) }
            return effect.outputImage?.cropped(to: b) ?? source
        }

        private func generated(_ name: String, _ params: [String: Any]) -> CIImage? {
            guard let effect = CIFilter(name: name),
                  params.keys.allSatisfy({ effect.inputKeys.contains($0) }) else { return nil }
            for (key, value) in params { effect.setValue(value, forKey: key) }
            return effect.outputImage
        }

        private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: b.minX + x * w, y: b.minY + y * h, width: w * width, height: h * height)
        }

        private func overlay(_ color: CIColor, in region: CGRect, over base: CIImage) -> CIImage {
            let area = region.intersection(b)
            guard !area.isEmpty, !area.isNull else { return base }
            return CIImage(color: color).cropped(to: area).composited(over: base).cropped(to: b)
        }

        private func rgba(_ r: CGFloat, _ g: CGFloat, _ blue: CGFloat, _ a: CGFloat = 1) -> CIColor {
            CIColor(red: r, green: g, blue: blue, alpha: a)
        }

        private func wave(_ hz: CGFloat, phase: CGFloat = 0) -> CGFloat {
            sin(time.truncatingRemainder(dividingBy: 1000) * hz * 2 * .pi + phase)
        }
        private func unit(_ value: CGFloat) -> CGFloat { value - floor(value) }
        private func random(_ index: Int, salt: CGFloat) -> CGFloat {
            unit(sin(CGFloat(index + 1) * 12.9898 + salt * 78.233) * 43758.5453)
        }

        // 이동/회전 후의 사각형이 항상 원본 크기를 덮도록 확대합니다.
        private func camera(zoom: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0, angle: CGFloat = 0,
                            stretchX: CGFloat = 1, stretchY: CGFloat = 1) -> CIImage {
            let c = abs(cos(angle)), sn = abs(sin(angle))
            let requiredX = (c * (w + 2 * abs(dx)) + sn * (h + 2 * abs(dy))) / w
            let requiredY = (sn * (w + 2 * abs(dx)) + c * (h + 2 * abs(dy))) / h
            let scale = max(zoom, requiredX / stretchX, requiredY / stretchY)
            let transform = CGAffineTransform(translationX: -b.midX, y: -b.midY)
                .concatenating(CGAffineTransform(scaleX: scale * stretchX, y: scale * stretchY))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: b.midX + dx, y: b.midY + dy))
            return image.clampedToExtent().transformed(by: transform).cropped(to: b)
        }

        private func controls(_ saturation: CGFloat, contrast: CGFloat = 1, brightness: CGFloat = 0, input: CIImage? = nil) -> CIImage {
            filter("CIColorControls", ["inputSaturation": saturation, "inputContrast": contrast,
                                       "inputBrightness": brightness], input: input)
        }

        private func tone(_ r: CGFloat, _ g: CGFloat, _ blue: CGFloat,
                          bias: (CGFloat, CGFloat, CGFloat) = (0, 0, 0),
                          saturation: CGFloat = 1, contrast: CGFloat = 1) -> CIImage {
            let base = controls(saturation, contrast: contrast)
            return filter("CIColorMatrix", [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: blue, w: 0),
                "inputBiasVector": CIVector(x: bias.0, y: bias.1, z: bias.2, w: 0)
            ], input: base)
        }

        private func glow(_ color: CIColor, x: CGFloat, y: CGFloat, radius: CGFloat, over base: CIImage) -> CIImage {
            let point = CGPoint(x: b.minX + x * w, y: b.minY + y * h)
            let area = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius).intersection(b)
            guard !area.isEmpty, !area.isNull, radius > 0,
                  let gradient = generated("CIRadialGradient", [
                    "inputCenter": CIVector(cgPoint: point), "inputRadius0": 0,
                    "inputRadius1": radius, "inputColor0": color,
                    "inputColor1": rgba(color.red, color.green, color.blue, 0)
                  ]) else { return base }
            return gradient.cropped(to: area).composited(over: base).cropped(to: b)
        }

        private func stripes(width: CGFloat, angle: CGFloat = 0, alpha: CGFloat = 0.2,
                             color: CIColor? = nil, over base: CIImage) -> CIImage {
            guard let stripe = generated("CIStripesGenerator", [
                "inputCenter": CIVector(x: 0, y: 0),
                "inputColor0": color ?? rgba(0, 0, 0, alpha),
                "inputColor1": rgba(0, 0, 0, 0),
                "inputWidth": max(1, width), "inputSharpness": 0.9
            ]) else { return base }
            // CIStripesGenerator의 세로 띠를 회전해 스캔라인으로 사용합니다.
            return stripe.transformed(by: CGAffineTransform(rotationAngle: angle)).cropped(to: b)
                .composited(over: base).cropped(to: b)
        }

        private func blur(_ radius: CGFloat, input: CIImage? = nil) -> CIImage {
            filter("CIGaussianBlur", ["inputRadius": max(0.5, radius)], input: input, clamp: true)
        }

        private func focus(radial: Bool) -> CIImage {
            let blurred = blur(s * 0.045)
            let mask: CIImage?
            if radial {
                mask = generated("CIRadialGradient", ["inputCenter": center,
                    "inputRadius0": s * 0.21, "inputRadius1": s * 0.60,
                    "inputColor0": rgba(1, 1, 1), "inputColor1": rgba(0, 0, 0)])
            } else {
                mask = generated("CILinearGradient", [
                    "inputPoint0": CIVector(x: b.midX, y: b.midY + h * 0.10),
                    "inputPoint1": CIVector(x: b.midX, y: b.maxY),
                    "inputColor0": rgba(1, 1, 1), "inputColor1": rgba(0, 0, 0)])
            }
            guard var mask else { return blurred }
            if !radial {
                let lower = mask.transformed(by: CGAffineTransform(translationX: 0, y: b.minY + b.maxY).scaledBy(x: 1, y: -1))
                mask = filter("CIMinimumCompositing", ["inputBackgroundImage": lower.cropped(to: b)], input: mask.cropped(to: b))
            }
            return filter("CIBlendWithMask", ["inputBackgroundImage": blurred, "inputMaskImage": mask.cropped(to: b)])
        }

        private func filmDust(scratches: Bool, input: CIImage? = nil) -> CIImage {
            var result = input ?? image
            let frame = floor(time * 9)
            for index in 0..<12 {
                let x = random(index, salt: frame + 1)
                let y = random(index, salt: frame + 2)
                let size = 0.002 + 0.005 * random(index, salt: frame + 3)
                let color = index.isMultiple(of: 3) ? rgba(0, 0, 0, 0.42) : rgba(1, 0.96, 0.88, 0.58)
                result = overlay(color, in: rect(x, y, size, size * w / h), over: result)
            }
            if scratches {
                for index in 0..<4 {
                    let x = random(index, salt: floor(time * 3) + 48)
                    result = overlay(rgba(0.98, 0.88, 0.64, 0.34), in: rect(x, 0, 0.0018, 1), over: result)
                }
            }
            return result
        }

        private func channelSplit(_ shift: CGFloat) -> CIImage {
            let red = filter("CIColorMatrix", [
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ], input: image.clampedToExtent().transformed(by: CGAffineTransform(translationX: shift, y: 0)).cropped(to: b))
            let cyan = filter("CIColorMatrix", ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0)],
                              input: image.clampedToExtent().transformed(by: CGAffineTransform(translationX: -shift * 0.5, y: 0)).cropped(to: b))
            return filter("CIAdditionCompositing", ["inputBackgroundImage": cyan], input: red)
        }

        private func shiftedPieces(blocks: Bool, thin: Bool) -> CIImage {
            var result = image
            let phase = floor(time * 7)
            for index in 0..<(thin ? 12 : 6) {
                let y = random(index, salt: phase + 10)
                let x = blocks ? random(index, salt: phase + 23) * 0.65 : 0
                let height: CGFloat = thin ? 0.025 : 0.09
                let area = rect(x, y, blocks ? 0.28 : 1, height).intersection(b)
                let dx = (random(index, salt: phase + 3) - 0.5) * w * (blocks ? 0.38 : 0.17)
                let moved = image.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: 0)).cropped(to: area)
                result = moved.composited(over: result).cropped(to: b)
            }
            return result
        }

        private func mirrored(horizontal: Bool) -> CIImage {
            let transform = horizontal
                ? CGAffineTransform(translationX: b.minX + b.maxX, y: 0).scaledBy(x: -1, y: 1)
                : CGAffineTransform(translationX: 0, y: b.minY + b.maxY).scaledBy(x: 1, y: -1)
            return image.transformed(by: transform).cropped(to: b)
        }

        private func tiled(columns: Int, rows: Int) -> CIImage {
            var result = image
            for row in 0..<rows {
                for col in 0..<columns {
                    let region = rect(CGFloat(col) / CGFloat(columns), CGFloat(row) / CGFloat(rows),
                                      1 / CGFloat(columns), 1 / CGFloat(rows))
                    let scale = max(region.width / w, region.height / h)
                    let transform = CGAffineTransform(translationX: -b.midX, y: -b.midY)
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(translationX: region.midX, y: region.midY))
                    result = image.transformed(by: transform).cropped(to: region).composited(over: result)
                }
            }
            return result.cropped(to: b)
        }

        private func border(_ color: CIColor, size: CGFloat) -> CIImage {
            let x = size / w, y = size / h
            var result = overlay(color, in: rect(0, 0, 1, y), over: image)
            result = overlay(color, in: rect(0, 1 - y, 1, y), over: result)
            result = overlay(color, in: rect(0, 0, x, 1), over: result)
            return overlay(color, in: rect(1 - x, 0, x, 1), over: result)
        }

        private func particles(_ kind: String) -> CIImage {
            var result = image
            let colors = [rgba(1, 0.45, 0.43, 0.85), rgba(0.32, 0.85, 1, 0.85),
                          rgba(1, 0.83, 0.30, 0.85), rgba(0.70, 0.51, 1, 0.85)]
            let count = kind == "rain_overlay" ? 24 : 14
            for index in 0..<count {
                let speed = 0.10 + 0.15 * random(index, salt: 6)
                let initial = random(index, salt: 1)
                let x = unit(initial + 0.03 * wave(0.45, phase: CGFloat(index)))
                let y = unit(random(index, salt: 2) - time * (kind == "rain_overlay" ? 1.5 : speed))
                let size = s * (0.007 + 0.012 * random(index, salt: 3))
                let point = CGPoint(x: b.minX + w * x, y: b.minY + h * y)
                if kind == "confetti" {
                    let region = CGRect(x: point.x, y: point.y, width: size, height: size * 1.8)
                    let angle = time * 2 + CGFloat(index)
                    let piece = CIImage(color: colors[index % colors.count]).cropped(to: region)
                        .transformed(by: CGAffineTransform(translationX: -region.midX, y: -region.midY)
                            .concatenating(CGAffineTransform(rotationAngle: angle))
                            .concatenating(CGAffineTransform(translationX: region.midX, y: region.midY)))
                    result = piece.composited(over: result).cropped(to: b)
                } else if kind == "rain_overlay" {
                    let drop = CIImage(color: rgba(0.68, 0.88, 1, 0.35))
                        .cropped(to: CGRect(x: -max(1, s * 0.0015), y: -s * 0.055, width: max(2, s * 0.003), height: s * 0.11))
                        .transformed(by: CGAffineTransform(rotationAngle: -0.22)
                            .concatenating(CGAffineTransform(translationX: point.x, y: point.y)))
                    result = drop.composited(over: result).cropped(to: b)
                } else if kind == "floating_bokeh" {
                    result = glow(rgba(1, 0.79, 0.49, 0.29), x: x, y: y, radius: size * 5, over: result)
                } else if kind == "sparkle_overlay" {
                    let alpha = 0.2 + 0.55 * pow(abs(wave(0.6, phase: CGFloat(index))), 3)
                    result = glow(rgba(1, 0.97, 0.75, alpha), x: x, y: y, radius: size * 2, over: result)
                    result = overlay(rgba(1, 1, 0.92, alpha), in: CGRect(x: point.x - size * 0.12, y: point.y - size,
                                                                          width: size * 0.24, height: size * 2), over: result)
                    result = overlay(rgba(1, 1, 0.92, alpha), in: CGRect(x: point.x - size, y: point.y - size * 0.12,
                                                                          width: size * 2, height: size * 0.24), over: result)
                } else {
                    result = glow(rgba(1, 1, 1, 0.90), x: x, y: y, radius: size, over: result)
                }
            }
            return result
        }

        // Core Image only: the same image graph is used by the sample, paused preview and export.
        private func camcorderText(_ text: String, height: CGFloat, x: CGFloat, y: CGFloat,
                                   rightAligned: Bool = false, over base: CIImage) -> CIImage {
            guard let glyph = generated("CITextImageGenerator", [
                "inputText": text, "inputFontName": "Menlo-Bold",
                "inputFontSize": max(12, height), "inputScaleFactor": 1
            ]), !glyph.extent.isEmpty, !glyph.extent.isInfinite, !glyph.extent.isNull else { return base }
            let normalized = glyph.transformed(by: CGAffineTransform(translationX: -glyph.extent.minX, y: -glyph.extent.minY))
            let scale = min(1, w * 0.66 / max(1, normalized.extent.width))
            let textImage = normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let left = rightAligned ? x - textImage.extent.width : x
            let positioned = textImage.transformed(by: CGAffineTransform(translationX: left, y: y))
            // A subtle dark shadow maintains legibility on bright footage.
            let shadow = positioned.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ]).transformed(by: CGAffineTransform(translationX: max(1, s * 0.002), y: -max(1, s * 0.002)))
            return positioned.composited(over: shadow.composited(over: base)).cropped(to: b)
        }

        private func camcorderVHS(_ settings: CamcorderVHSSettings) -> CIImage {
            let noise = CGFloat(settings.noiseAmount)
            let shift = s * noise * (0.004 + 0.006 * abs(wave(0.65)))
            let separated = noise > 0 ? channelSplit(shift) : image
            var result = controls(0.83, contrast: 0.91, brightness: 0.025, input: separated)
            if noise > 0 {
                result = stripes(width: max(1, s * 0.004), angle: .pi / 2,
                                 alpha: 0.22 * noise, over: result)
                if let grain = CIFilter(name: "CIRandomGenerator")?.outputImage {
                    let texture = grain.transformed(by: CGAffineTransform(translationX: floor(time * 24), y: floor(time * 11)))
                        .cropped(to: b).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.17 * noise)])
                    result = texture.composited(over: result).cropped(to: b)
                }
                let band = unit(time * 0.19 + 0.25)
                let region = rect(0, band, 1, 0.018).intersection(b)
                let moved = result.clampedToExtent()
                    .transformed(by: CGAffineTransform(translationX: w * 0.017 * noise * wave(1.7), y: 0))
                    .cropped(to: region)
                result = moved.composited(over: result).cropped(to: b)
            }
            let white = rgba(1, 1, 1, 0.90)
            let line = max(1, s * 0.004)
            let insetX = w * 0.055, insetY = h * 0.075
            let corner = s * 0.105
            if settings.showFrame {
                for x in [b.minX + insetX, b.maxX - insetX - line] {
                    for y in [b.minY + insetY, b.maxY - insetY - line] {
                        let horizontalX = x < b.midX ? x : x - corner + line
                        let verticalY = y < b.midY ? y : y - corner + line
                        result = overlay(white, in: CGRect(x: horizontalX, y: y, width: corner, height: line), over: result)
                        result = overlay(white, in: CGRect(x: x, y: verticalY, width: line, height: corner), over: result)
                    }
                }
            }
            let fontSize = max(12, s * 0.046)
            if settings.showREC {
                let right = b.maxX - insetX - line * 3
                let y = b.maxY - insetY - fontSize * 1.45
                result = camcorderText("REC", height: fontSize, x: right, y: y, rightAligned: true, over: result)
                if unit(time * 1.0) < 0.65 {
                    let dot = s * 0.012
                    result = glow(rgba(1, 0.13, 0.16, 1), x: (right - fontSize * 2.5 - b.minX) / w,
                                  y: (y + fontSize * 0.48 - b.minY) / h, radius: dot, over: result)
                }
            }
            let lines = settings.stampLines
            let stampSize = max(12, s * 0.035)
            for (index, text) in lines.enumerated() {
                let y = b.minY + insetY + line * 3 + CGFloat(lines.count - 1 - index) * stampSize * 1.15
                result = camcorderText(text, height: stampSize, x: b.minX + insetX + line * 3, y: y, over: result)
            }
            return result.cropped(to: b)
        }

        func render(_ kind: String, duration: CGFloat, camcorder: CamcorderVHSSettings? = nil) -> CIImage? {
            switch kind {
            case "camcorder_vhs": return camcorderVHS(camcorder ?? .sample)
            // 움직임: 모서리가 비지 않도록 확대량을 자동 보정합니다.
            case "sway":
                return camera(zoom: 1.04, angle: 0.045 * wave(0.35, phase: 0.7))
            case "handheld":
                return camera(zoom: 1.08, dx: w * (0.017 * wave(1.3) + 0.008 * wave(3.7)),
                              dy: h * 0.018 * wave(1.7, phase: 0.8), angle: 0.014 * wave(2.2))
            case "impact_zoom":
                let phase = unit(time * 0.9)
                return camera(zoom: 1 + 0.29 * exp(-phase * 7))
            case "breathing_zoom":
                return camera(zoom: 1.075 + 0.06 * wave(0.25, phase: 0.6))
            case "pendulum":
                return camera(zoom: 1.16, dx: w * 0.065 * wave(0.45, phase: 0.8))
            case "vertical_drift":
                return camera(zoom: 1.15, dy: h * 0.06 * sin(min(1, time / duration) * 2 * .pi + 0.8))
            case "orbit":
                return camera(zoom: 1.16, dx: w * 0.05 * wave(0.35),
                              dy: h * 0.05 * wave(0.35, phase: .pi / 2), angle: 0.035 * wave(0.35))
            case "elastic_zoom":
                let phase = unit(time * 0.7)
                return camera(zoom: 1.12 + 0.12 * exp(-phase * 3) * cos(phase * 5 * .pi),
                              stretchX: 1 + 0.055 * wave(1.4), stretchY: 1 - 0.04 * wave(1.4))

            // 필름
            case "film_dust": return filmDust(scratches: false)
            case "film_scratches": return filmDust(scratches: true)
            case "super8":
                let vintage = tone(1.08, 0.94, 0.78, bias: (0.035, 0.015, 0), saturation: 0.78, contrast: 1.16)
                let v = filter("CIVignette", ["inputIntensity": 1.1, "inputRadius": s * 0.65], input: vintage)
                return filmDust(scratches: true, input: v)
            case "washed_90s": return tone(0.96, 0.97, 0.90, bias: (0.10, 0.07, 0.12), saturation: 0.68, contrast: 0.86)
            case "matte_film": return controls(0.65, contrast: 0.78, brightness: 0.06, input: filter("CIPhotoEffectTonal"))
            case "film_burn":
                let x = 0.12 + 0.13 * wave(0.45)
                return glow(rgba(1, 0.36, 0.08, 0.78), x: x, y: 0.75, radius: s * 0.8, over: image)

            // 조명: 전부 프레임 상대 좌표로 계산해 세로/가로 영상과 내보내기 해상도에 대응합니다.
            case "light_leak": return glow(rgba(1, 0.25, 0.22, 0.56), x: -0.09, y: 0.4 + 0.28 * wave(0.4), radius: w * 0.70, over: image)
            case "golden_flare":
                let x = 0.85 + 0.15 * wave(0.20)
                let lit = glow(rgba(1, 0.89, 0.55, 0.65), x: x, y: 0.89, radius: s * 0.9, over: image)
                return glow(rgba(1, 0.64, 0.28, 0.22), x: 0.35, y: 0.35, radius: s * 0.22, over: lit)
            case "blue_flare": return glow(rgba(0.36, 0.71, 1, 0.65), x: 0.72 + 0.18 * wave(0.3), y: 0.8, radius: s * 0.7, over: image)
            case "soft_spotlight":
                let dark = controls(0.92, contrast: 1.1, brightness: -0.14)
                return glow(rgba(1, 0.95, 0.83, 0.48), x: 0.5 + 0.25 * wave(0.27), y: 0.65, radius: s * 0.62, over: dark)
            case "rainbow_leak":
                var result = image
                let colors = [rgba(1, 0.16, 0.33, 0.4), rgba(1, 0.82, 0.2, 0.4), rgba(0.2, 0.85, 0.64, 0.4), rgba(0.27, 0.47, 1, 0.4)]
                for index in colors.indices {
                    result = glow(colors[index], x: CGFloat(index) / 3 + 0.10 * wave(0.25), y: 0.9, radius: s * 0.52, over: result)
                }
                return result
            case "neon_glow":
                let neon = filter("CIHueAdjust", ["inputAngle": 0.45 * wave(0.30)], input: controls(1.8, contrast: 1.25))
                return filter("CIBloom", ["inputRadius": s * 0.025, "inputIntensity": 0.9], input: neon, clamp: true)
            case "soft_halo": return glow(rgba(1, 0.96, 0.86, 0.38), x: 0.5, y: 0.5, radius: s * 0.77, over: image)
            case "duotone_light":
                let left = glow(rgba(0.96, 0.22, 0.60, 0.5), x: 0.06, y: 0.6, radius: w * 0.82, over: image)
                return glow(rgba(0.14, 0.73, 1, 0.45), x: 0.97, y: 0.4 + 0.2 * wave(0.25), radius: w * 0.68, over: left)
            case "light_sweep":
                return glow(rgba(1, 1, 0.9, 0.48), x: unit(time * 0.36 + 0.2), y: 0.55, radius: s * 0.56, over: image)
            case "prism_light":
                let base = channelSplit(s * (0.003 + 0.006 * abs(wave(0.6))))
                return glow(rgba(0.8, 0.55, 1, 0.36), x: 0.8, y: 0.7, radius: s * 0.6, over: base)

            // 색감
            case "teal_orange":
                let toned = filter("CIColorMatrix", [
                    "inputRVector": CIVector(x: 1.14, y: 0.04, z: -0.10, w: 0),
                    "inputGVector": CIVector(x: -0.04, y: 1.04, z: 0.05, w: 0),
                    "inputBVector": CIVector(x: -0.13, y: 0.21, z: 0.93, w: 0),
                    "inputBiasVector": CIVector(x: 0.01, y: 0.025, z: 0.02, w: 0)
                ])
                return controls(1.15, contrast: 1.12, input: toned)
            case "pastel": return tone(0.9, 0.93, 1, bias: (0.12, 0.12, 0.10), saturation: 0.60, contrast: 0.85)
            case "sakura": return tone(1.07, 0.86, 1.03, bias: (0.09, 0.025, 0.08), saturation: 0.86, contrast: 0.92)
            case "ocean": return tone(0.81, 1.01, 1.16, bias: (0, 0.04, 0.055), saturation: 1.06)
            case "earth": return tone(1.04, 0.98, 0.72, bias: (0.035, 0.025, 0), saturation: 0.76, contrast: 1.08)
            case "moonlight": return tone(0.68, 0.81, 1.13, bias: (0, 0, 0.05), saturation: 0.54, contrast: 1.24)
            case "golden_hour": return tone(1.13, 1.02, 0.70, bias: (0.085, 0.025, 0), saturation: 1.08, contrast: 0.97)
            case "lavender": return tone(1.01, 0.82, 1.14, bias: (0.05, 0.045, 0.09), saturation: 0.72, contrast: 0.94)
            case "high_contrast": return controls(1.13, contrast: 1.55)
            case "hue_cycle": return filter("CIHueAdjust", ["inputAngle": unit(time * 0.22 + 0.16) * 2 * CGFloat.pi])

            // 왜곡
            case "fisheye": return filter("CIBumpDistortion", ["inputCenter": center, "inputRadius": s * 0.72, "inputScale": 0.65], clamp: true)
            case "pinch": return filter("CIPinchDistortion", ["inputCenter": center, "inputRadius": s * 0.70, "inputScale": 0.62], clamp: true)
            case "ripple":
                return filter("CIBumpDistortionLinear", ["inputCenter": CIVector(x: b.midX, y: b.midY + h * 0.27 * wave(0.55)),
                    "inputRadius": s * 0.22, "inputAngle": 0.3, "inputScale": 0.42 * wave(0.8, phase: 0.9)], clamp: true)
            case "vortex": return filter("CIVortexDistortion", ["inputCenter": center, "inputRadius": s * 0.68, "inputAngle": 2.1 + 1.2 * wave(0.45)], clamp: true)
            case "torus": return filter("CITorusLensDistortion", ["inputCenter": center, "inputRadius": s * 0.33, "inputWidth": s * 0.15, "inputRefraction": 1.35], clamp: true)
            case "stretch_h": return camera(stretchX: 1.28)
            case "stretch_v": return camera(stretchY: 1.28)
            case "circular_wrap": return filter("CICircularWrap", ["inputCenter": center, "inputRadius": s * 0.38, "inputAngle": 0.8])
            case "glass_blocks":
                let glass = filter("CIPixellate", ["inputCenter": center, "inputScale": max(5, s / 18)])
                return stripes(width: max(1, s / 36), alpha: 0.10, over: controls(0.92, contrast: 1.22, input: glass))
            case "hex_glass": return filter("CIHexagonalPixellate", ["inputCenter": center, "inputScale": max(5, s / 20)])
            case "wobble":
                return filter("CIBumpDistortion", ["inputCenter": CIVector(x: b.midX + w * 0.13 * wave(0.65), y: b.midY + h * 0.10 * wave(0.8)),
                    "inputRadius": s * 0.65, "inputScale": 0.35 * wave(0.9, phase: 0.9)], clamp: true)

            // 블러
            case "zoom_blur": return filter("CIZoomBlur", ["inputCenter": center, "inputAmount": 22], clamp: true)
            case "vertical_blur": return filter("CIMotionBlur", ["inputRadius": s * 0.04, "inputAngle": CGFloat.pi / 2], clamp: true)
            case "diagonal_blur": return filter("CIMotionBlur", ["inputRadius": s * 0.045, "inputAngle": CGFloat.pi / 4], clamp: true)
            case "disc_blur": return filter("CIDiscBlur", ["inputRadius": max(2, s * 0.026)], clamp: true)
            case "soft_focus": return filter("CIGloom", ["inputRadius": s * 0.045, "inputIntensity": 0.75], clamp: true)
            case "tilt_shift": return focus(radial: false)
            case "radial_focus": return focus(radial: true)
            case "blur_pulse": return blur(s * (0.009 + 0.035 * (0.5 + 0.5 * wave(0.8))))

            // 디지털: 실제 소스의 채널/영역을 변형하며 이전 프레임 저장을 요구하지 않습니다.
            case "scanlines": return stripes(width: max(1, s * 0.006), angle: .pi / 2, alpha: 0.16 + 0.06 * wave(0.8), over: image)
            case "crt_green":
                let green = tone(0.28, 1.1, 0.32, bias: (0, 0.05, 0), saturation: 0, contrast: 1.28)
                return stripes(width: max(1, s * 0.006), angle: .pi / 2, alpha: 0.24 + 0.04 * wave(0.5), over: green)
            case "pixel_wave": return filter("CIPixellate", ["inputCenter": center, "inputScale": max(2, s * (0.022 + 0.018 * wave(0.8)))])
            case "rgb_wave": return channelSplit(s * (0.009 + 0.018 * abs(wave(1.2))))
            case "signal_shift": return shiftedPieces(blocks: false, thin: false)
            case "datamosh_style": return shiftedPieces(blocks: true, thin: false)
            case "pixel_sort_style": return shiftedPieces(blocks: false, thin: true)
            case "digital_grid":
                let line = stripes(width: max(1, s / 48), alpha: 0.14, over: image)
                return stripes(width: max(1, s / 48), angle: .pi / 2, alpha: 0.14, over: line)
            case "blueprint_screen":
                let blue = tone(0.38, 0.77, 1.24, bias: (0.015, 0.08, 0.18), saturation: 0.1, contrast: 1.15)
                return stripes(width: max(1, s / 32), angle: .pi / 2, alpha: 0.16, color: rgba(0.52, 0.90, 1, 0.14), over: blue)

            // 아트
            case "ink":
                let lines = filter("CILineOverlay", ["inputNRNoiseLevel": 0.05, "inputEdgeIntensity": 0.75, "inputThreshold": 0.12, "inputContrast": 45])
                return lines.composited(over: CIImage(color: .white).cropped(to: b))
            case "pencil":
                let gray = controls(0)
                let inverse = filter("CIColorInvert", input: gray)
                let soft = blur(s * 0.012, input: inverse)
                return filter("CIColorDodgeBlendMode", ["inputBackgroundImage": gray], input: soft)
            case "halftone": return filter("CICMYKHalftone", ["inputCenter": center, "inputWidth": max(4, s / 90), "inputAngle": 0.2, "inputSharpness": 0.75])
            case "pointillism": return filter("CIPointillize", ["inputCenter": center, "inputRadius": max(3, s / 110)])
            case "woodcut": return filter("CIHatchedScreen", ["inputCenter": center, "inputWidth": max(4, s / 85), "inputAngle": 0.65, "inputSharpness": 0.9], input: controls(0, contrast: 1.35))
            case "pop_art": return controls(1.8, contrast: 1.28, input: filter("CIColorPosterize", ["inputLevels": 4]))

            // 분할과 반사
            case "mirror_vertical": return mirrored(horizontal: false)
            case "mirror_left": return mirrored(horizontal: true).cropped(to: rect(0.5, 0, 0.5, 1)).composited(over: image)
            case "mirror_right": return mirrored(horizontal: true).cropped(to: rect(0, 0, 0.5, 1)).composited(over: image)
            case "mirror_top": return mirrored(horizontal: false).cropped(to: rect(0, 0, 1, 0.5)).composited(over: image)
            case "mirror_bottom": return mirrored(horizontal: false).cropped(to: rect(0, 0.5, 1, 0.5)).composited(over: image)
            case "split_two": return tiled(columns: 2, rows: 1)
            case "split_four": return tiled(columns: 2, rows: 2)
            case "kaleidoscope": return filter("CIKaleidoscope", ["inputCenter": center, "inputCount": 6, "inputAngle": time * 0.32], clamp: true)
            case "triangle_tile": return filter("CITriangleTile", ["inputCenter": center, "inputWidth": s * 0.35, "inputAngle": time * 0.25], clamp: true)

            // 프레임과 오버레이
            case "cinema_bars":
                return overlay(.black, in: rect(0, 0.88, 1, 0.12), over: overlay(.black, in: rect(0, 0, 1, 0.12), over: image))
            case "white_border": return border(.white, size: s * 0.035)
            case "black_border": return border(.black, size: s * 0.045)
            case "film_frame":
                var result = overlay(.black, in: rect(0, 0, 0.075, 1), over: image)
                result = overlay(.black, in: rect(0.925, 0, 0.075, 1), over: result)
                for index in 0..<8 {
                    let y = (CGFloat(index) + 0.3) / 8
                    result = overlay(rgba(0.86, 0.80, 0.68), in: rect(0.018, y, 0.039, 0.065), over: result)
                    result = overlay(rgba(0.86, 0.80, 0.68), in: rect(0.943, y, 0.039, 0.065), over: result)
                }
                return result
            case "viewfinder":
                var result = image
                let color = rgba(1, 1, 1, 0.82)
                for x in [CGFloat(0.06), 0.83] {
                    for y in [CGFloat(0.08), 0.89] {
                        result = overlay(color, in: rect(x, y, 0.11, 0.006), over: result)
                    }
                }
                for x in [CGFloat(0.06), 0.934] {
                    for y in [CGFloat(0.08), 0.81] {
                        result = overlay(color, in: rect(x, y, 0.006, 0.086), over: result)
                    }
                }
                result = overlay(color, in: rect(0.48, 0.497, 0.04, 0.006), over: result)
                return overlay(color, in: rect(0.497, 0.48, 0.006, 0.04), over: result)
            case "letterbox_pulse":
                let bar = 0.06 + 0.045 * (0.5 + 0.5 * wave(0.4))
                return overlay(.black, in: rect(0, 1 - bar, 1, bar), over: overlay(.black, in: rect(0, 0, 1, bar), over: image))
            case "confetti", "snow_overlay", "rain_overlay", "floating_bokeh", "sparkle_overlay": return particles(kind)
            default: return nil
            }
        }
    }
}
