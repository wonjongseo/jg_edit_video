import AVFoundation
import CoreImage
import UIKit

// 정지 미리보기와 AVFoundation 커스텀 합성은 같은 프레임 렌더링 함수를 사용합니다.
enum FrameRenderPipeline {
    static func normalize(_ image: CIImage, to size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, size.width > 0, size.height > 0 else { return image }
        let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height))
        return image.transformed(by: transform).cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func preparedImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
                                      colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip], motionPreviewTime: Double? = nil) -> CIImage {
        // AVFoundation과 AVAssetImageGenerator는 원본보다 작은 버퍼를 반환할 수 있습니다.
        // transform을 계산한 트랙의 naturalSize 좌표계로 먼저 맞춥니다.
        var image = normalize(source, to: plane.sourceSize)
        let sourceBounds = image.extent
        if let cube = plane.chromaData {
            image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
        }
        if let override = colorOverrides[plane.clip.id] {
            image = ColorFilterRenderer.render(override.grade, image: image, bounds: sourceBounds,
                                               lut: override.lut, hslData: override.hsl, curveData: override.curve)
        } else {
            let clip = canvasOverrides[plane.clip.id] ?? plane.clip
            let logical = canvasOverrides[plane.clip.id] != nil ? (motionPreviewTime ?? time) : time
            let local = plane.effectLocalTime ?? max(0, logical - plane.start)
            image = ColorFilterRenderer.render(ClipColorGrade(clip.animatedColor(at: local)), image: image, bounds: sourceBounds,
                                               lut: plane.lut, hslData: plane.hslData, curveData: plane.rgbCurveData)
        }
        let localTime = plane.effectLocalTime ?? max(0, time - plane.start)
        for activeEffect in plane.clip.allEffects {
            let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
            let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
            guard localTime >= effectStart, localTime < effectEnd, activeEffect.intensity > 0 else { continue }
            image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
                                              time: localTime - effectStart, duration: effectEnd - effectStart,
                                              intensity: activeEffect.intensity, timelineTime: time)
        }
        image = image.cropped(to: sourceBounds)
        let flipSource = CGAffineTransform(translationX: 0, y: sourceBounds.height).scaledBy(x: 1, y: -1)
        let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
        let canvasClip = canvasOverrides[plane.clip.id] ?? plane.clip
        var transform = plane.transform
        var cropPlacement = plane.cropPlacement
        if plane.pip == nil, canvasOverrides[plane.clip.id] != nil,
           (canvasClip.canvasScale != plane.clip.canvasScale || canvasClip.canvasFill != plane.clip.canvasFill ||
           canvasClip.canvasX != plane.clip.canvasX || canvasClip.canvasY != plane.clip.canvasY ||
           canvasClip.canvasCenterX != plane.clip.canvasCenterX || canvasClip.canvasCenterY != plane.clip.canvasCenterY ||
           canvasClip.alignment != plane.clip.alignment) {
            let box = cropPlacement ?? CGRect(origin: .zero, size: plane.sourceSize).applying(transform).standardized
            if box.width > 0, box.height > 0 {
                let rect = CanvasPlacement.rect(source: box.size, canvas: bounds.size, clip: canvasClip)
                let factor = rect.width / box.width
                transform = transform.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
                    .concatenating(CGAffineTransform(scaleX: factor, y: factor))
                    .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
                if cropPlacement != nil { cropPlacement = rect }
            }
        }
        image = image.transformed(by: flipSource.concatenating(transform).concatenating(flipCanvas))
        if let placement = cropPlacement {
            // 키프레임/전환이 적용되기 전에 물리적으로 잘라내므로 잘린 픽셀이 다시 보이지 않습니다.
            let cropBounds = CGRect(x: placement.minX, y: bounds.height - placement.maxY,
                                    width: placement.width, height: placement.height)
            image = image.cropped(to: cropBounds)
        }
        if let mode = plane.clip.automaticCutout {
            image = AutomaticCutoutRenderer.apply(image, mode: mode)
        }
        return image
    }

    private static func mainImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
                                  colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip],
                                  motionPreviewTime: Double? = nil) -> CIImage {
        var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides, motionPreviewTime: motionPreviewTime)
        let clip = canvasOverrides[plane.clip.id] ?? plane.clip
        if let sourceMask = plane.maskImage, image.extent.width > 0, image.extent.height > 0 {
            let box = image.extent
            let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: box.width/sourceMask.extent.width,
                                                                    y: box.height/sourceMask.extent.height)
                .concatenating(CGAffineTransform(translationX: box.minX, y: box.minY)))
            image = image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: box), kCIInputMaskImageKey: mask
            ]).cropped(to: box)
        }
        // 정적 캔버스 배치와 색 보정 뒤에 메인 영상 모션을 적용합니다.
        let motionTime = canvasOverrides[plane.clip.id] != nil ? (motionPreviewTime ?? time) : time
        let motion = clip.visualMotion(at: plane.effectLocalTime ?? max(0,motionTime-plane.start))
        if clip.mainMotion?.isEmpty == false {
            image = image.transformed(by: MainVisualMotion.transform(motion,in:bounds))
        }
        let output = CanvasBackgroundRenderer.render(CanvasBackdrop.parse(clip.backdrop), source: image,
                                                       photo: plane.backgroundImage, bounds: bounds, legacy: clip.backdrop)
        if plane.clip.fadeIn == true {
            let local = plane.effectLocalTime ?? max(0,time-plane.start)
            let alpha = min(1,max(0,local/max(0.001,min(0.5,plane.clip.duration))))
            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: alpha)])
        }
        if motion.opacity < 1 {
            let alpha = min(1,max(0,motion.opacity))
            image = image.applyingFilter("CIColorMatrix",parameters:["inputAVector":CIVector(x:0,y:0,z:0,w:alpha)])
        }
        return image.composited(over: output).cropped(to: bounds)
    }

    static func render(scene: FrameInstruction, time: Double, bounds: CGRect,
                       colorOverrides: [UUID: ResolvedPreviewColor] = [:], canvasOverrides: [UUID: EditClip] = [:], pipOverrides: [UUID: VideoLayer] = [:], motionPreviewTime: Double? = nil, sourceImage: (FramePlane) -> CIImage?) throws -> CIImage {
        guard let main = scene.planes.first(where: { $0.pip == nil }),
              let mainFrame = sourceImage(main) else {
            throw CompositionError.missingCompositionFrame(time)
        }
        var output = mainImage(mainFrame, plane: main, time: time, bounds: bounds,
                               colorOverrides: colorOverrides, canvasOverrides: canvasOverrides, motionPreviewTime:motionPreviewTime)
        if let transition = scene.transition {
            let other = mainImage(CIImage(cgImage: transition.heldFrame), plane: transition.other, time: time, bounds: bounds,
                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
            output = TransitionRenderer.render(transition.kind,
                from: transition.primaryIsIncoming ? other : output,
                to: transition.primaryIsIncoming ? output : other,
                bounds: bounds, progress: transition.progress(at: time))
        }
        // PIP/자막/스티커는 전환된 메인 영상 위에 그대로 합성합니다.
        for plane in scene.planes {
            guard let originalPIP = plane.pip, let source = sourceImage(plane) else { continue }
            let pip = pipOverrides[originalPIP.id] ?? originalPIP
            var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
                                      colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
            let box = image.extent
            let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
            let transformTime = pipOverrides[pip.id] != nil ? (motionPreviewTime ?? time) : time
            // The original plane already includes the original static scale.
            let scale = pip.scale(at: transformTime) / originalPIP.safeScale
            var fallback = normalized
            if pipOverrides[pip.id] != nil {
                let staticRatio = pip.safeScale / originalPIP.safeScale
                if let slot = pip.layoutIndex {
                    let slot = max(0, slot)
                    fallback = CGPoint(x: 0.04 + Double(slot % 3) * 0.315 + Double(box.width) * staticRatio / Double(bounds.width) / 2,
                                       y: 0.04 + Double((slot / 3) % 3) * 0.29 + Double(box.height) * staticRatio / Double(bounds.height) / 2)
                } else {
                    fallback.x += CGFloat(Double(box.width) * (staticRatio - 1) / Double(bounds.width) / 2)
                    fallback.y += CGFloat(Double(box.height) * (staticRatio - 1) / Double(bounds.height) / 2)
                }
                fallback.x = pip.x.map { CGFloat($0) } ?? fallback.x
                fallback.y = pip.y.map { CGFloat($0) } ?? fallback.y
            }
            let pos = MotionPoint.position(pip.motion, at: transformTime - pip.start, fallback: fallback)
            if let sourceMask = plane.maskImage, box.width > 0, box.height > 0 {
                let maskBox: CGRect
                if pip.maskShape == nil && pip.circleMask == true {
                    let side = min(box.width, box.height)
                    maskBox = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
                } else { maskBox = box }
                let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: maskBox.width / sourceMask.extent.width, y: maskBox.height / sourceMask.extent.height)
                    .concatenating(CGAffineTransform(translationX: maskBox.minX, y: maskBox.minY)))
                image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
            }
            let angle = -pip.rotation(at: transformTime) * .pi / 180
            image = image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: pos.x * bounds.width, y: (1-pos.y) * bounds.height)))
            if pip.opacity(at: transformTime) < 1 {
                let alpha = CGFloat(pip.opacity(at: transformTime))
                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
            }
            if let filter = AdvancedBlendMode.filter(pip.blendMode) {
                output = image.applyingFilter(filter, parameters: [kCIInputBackgroundImageKey: output]).cropped(to: bounds)
            } else {
                output = image.composited(over: output)
            }
        }
        for art in scene.artwork {
            let item = art.overlay
            let interval = item.interval(duration: scene.duration)
            guard time >= interval.lowerBound && time < interval.upperBound else { continue }
            let pos = MotionPoint.position(item.motion, at: time, fallback: CGPoint(x: item.x, y: item.y))
            let sourceImage: CIImage
            if let frame = GIFFrames.frame(art.frames, at: time - interval.lowerBound) {
                let raw = CIImage(cgImage: frame)
                let target = item.size(in: bounds.size)
                let factor = min(target.width / max(1, raw.extent.width), target.height / max(1, raw.extent.height))
                sourceImage = raw.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            } else { sourceImage = art.image }
            let animation = OverlayAnimationState.value(for: item, time: time, duration: scene.duration)
            let imageBounds = sourceImage.extent
            var image = sourceImage.transformed(by: CGAffineTransform(translationX: -imageBounds.midX, y: -imageBounds.midY)
                .concatenating(CGAffineTransform(scaleX: animation.scale * item.scale(at: time) / item.safeScale, y: animation.scale * item.scale(at: time) / item.safeScale))
                .concatenating(CGAffineTransform(rotationAngle: -(item.rotation(at: time) + animation.rotation) * .pi / 180))
                .concatenating(CGAffineTransform(translationX: (pos.x + animation.x) * bounds.width, y: (1 - pos.y - animation.y) * bounds.height)))
            let opacity = item.opacity(at: time) * animation.opacity
            if opacity < 1 {
                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
            }
            output = image.composited(over: output)
        }
        return output.cropped(to: bounds)
    }
}
