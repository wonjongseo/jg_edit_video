import AVFoundation
import CoreImage
import UIKit

// 정지 미리보기와 AVFoundation 커스텀 합성은 같은 프레임 렌더링 함수를 사용합니다.
enum FrameRenderPipeline {
    static func normalize(_ image: CIImage, to size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, size.width > 0, size.height > 0 else { return image }
        if extent.origin == .zero && extent.size == size { return image }
        let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height))
        return image.transformed(by: transform).cropped(to: CGRect(origin: .zero, size: size))
    }

    // Quantized and bounded caches prevent a 32³ chroma cube or mask allocation on every frame.
    private static let animatedCubes: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>(); cache.countLimit = 24; cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private static let animatedMasks: NSCache<NSString, CIImage> = {
        let cache = NSCache<NSString, CIImage>(); cache.countLimit = 48; cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
    static func clearCaches() {
        animatedCubes.removeAllObjects()
        animatedMasks.removeAllObjects()
    }

    private static func quantized(_ value: Double) -> Double { (value * 64).rounded() / 64 }

    private static func animatedChroma(plane: FramePlane, clip: EditClip, pip: VideoLayer?, tracks: VisualMotionTracks, value: VisualMotionValue) -> Data? {
        guard tracks[.chromaStrength]?.isEmpty == false else { return plane.chromaData }
        let strength = quantized(value.scalar(.chromaStrength))
        if var chroma = clip.advancedChroma {
            chroma.tolerance = min(0.8,max(0.01,strength))
            let key = "advanced|\(chroma.red)|\(chroma.green)|\(chroma.blue)|\(chroma.tolerance)|\(chroma.softness)|\(chroma.spill)" as NSString
            if let cached = animatedCubes.object(forKey: key) { return cached as Data }
            let data = chroma.cube()
            animatedCubes.setObject(data as NSData, forKey: key, cost: data.count)
            return data
        }
        if var layer = pip, layer.greenScreen == true {
            layer.chromaStrength = strength
            let key = "legacy|\(layer.chromaColor ?? "green")|\(strength)" as NSString
            if let cached = animatedCubes.object(forKey: key) { return cached as Data }
            let data = layer.chromaCube()
            animatedCubes.setObject(data as NSData, forKey: key, cost: data.count)
            return data
        }
        return plane.chromaData
    }

    private static func animatedMask(plane: FramePlane, clip: EditClip, pip: VideoLayer?, tracks: VisualMotionTracks, value: VisualMotionValue) -> CIImage? {
        guard VisualMotionChannel.maskChannels.contains(where: { tracks[$0]?.isEmpty == false }) else { return plane.maskImage }
        var mask = clip.advancedMask
        if mask == nil, let pip, let shape = pip.maskShape ?? (pip.circleMask == true ? "circle" : nil) {
            mask = AdvancedMask(shape: shape, scale: pip.maskScale ?? 1, x: pip.maskX ?? 0.5,
                                y: pip.maskY ?? 0.5, feather: pip.maskFeather ?? 0, inverted: pip.maskInverted == true)
        }
        guard var settings = mask, settings.shape != "none" else { return plane.maskImage }
        settings.scale = quantized(value.scalar(.maskScale)); settings.x = quantized(value.scalar(.maskX))
        settings.y = quantized(value.scalar(.maskY)); settings.feather = quantized(value.scalar(.maskFeather))
        let key = "\(settings.shape)|\(settings.scale)|\(settings.x)|\(settings.y)|\(settings.feather)|\(settings.inverted)" as NSString
        if let cached = animatedMasks.object(forKey: key) { return cached }
        guard let image = LayerMask.make(settings: settings) else { return plane.maskImage }
        animatedMasks.setObject(image, forKey: key, cost: 256 * 256)
        return image
    }

    private static func preparedImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
                                      colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip],
                                      motionPreviewTime: Double? = nil, pipOverride: VideoLayer? = nil,
                                      evaluatedPose: VisualMotionValue? = nil,
                                      cutoutQuality: AutomaticCutoutRenderer.Quality = .playback,
                                      cutout: ((CIImage, String, AutomaticCutoutRenderer.Quality) -> CIImage)? = nil) -> CIImage {
        // AVFoundation과 AVAssetImageGenerator는 원본보다 작은 버퍼를 반환할 수 있습니다.
        // transform을 계산한 트랙의 naturalSize 좌표계로 먼저 맞춥니다.
        var image = normalize(source, to: plane.sourceSize)
        let sourceBounds = image.extent
        let clip = canvasOverrides[plane.clip.id] ?? pipOverride?.clip ?? plane.clip
        let pip = pipOverride ?? plane.pip
        let logical = (canvasOverrides[plane.clip.id] != nil || pipOverride != nil) ? (motionPreviewTime ?? time) : time
        let local = plane.effectLocalTime ?? max(0, logical - plane.start)
        let evaluationTime = plane.start + local
        let tracks = pip?.visualTracks ?? clip.mainMotion ?? VisualMotionTracks()
        let pose = evaluatedPose ?? pip?.motionValue(at: evaluationTime, position: .zero) ?? clip.visualMotion(at: local)
        if let cube = animatedChroma(plane: plane, clip: clip, pip: pip, tracks: tracks, value: pose) {
            image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube])
        }
        if let override = colorOverrides[plane.clip.id] {
            image = ColorFilterRenderer.render(override.grade, image: image, bounds: sourceBounds,
                                               lut: override.lut, hslData: override.hsl, curveData: override.curve)
        } else {
            let base = pip == nil ? clip : clip.animatedColor(at: local)
            let animated = base.applyingMotionColor(pose.colorValues, tracks: tracks)
            image = ColorFilterRenderer.render(ClipColorGrade(animated), image: image, bounds: sourceBounds,
                                               lut: plane.lut, hslData: plane.hslData, curveData: plane.rgbCurveData)
        }
        let localTime = plane.effectLocalTime ?? max(0, time - plane.start)
        for activeEffect in plane.clip.allEffects {
            let effectStart = min(plane.clip.duration, max(0, activeEffect.start))
            let effectEnd = min(plane.clip.duration, max(effectStart, activeEffect.end))
            let intensity = activeEffect.intensity * (tracks[.effectIntensity]?.isEmpty == false ? pose.scalar(.effectIntensity) : 1)
            guard localTime >= effectStart, localTime < effectEnd, intensity > 0 else { continue }
            image = VideoEffectRenderer.apply(activeEffect.kind, image: image, bounds: sourceBounds,
                                              time: localTime - effectStart, duration: effectEnd - effectStart,
                                              intensity: intensity, timelineTime: time, camcorder: activeEffect.camcorder)
        }
        image = image.cropped(to: sourceBounds)
        let sourceTime = clip.start + local * min(10, max(0.25, clip.speed))
        if let analysis = clip.subjectMosaic {
            image = trackedMosaic(image, analysis: analysis, file: clip.fileName, time: sourceTime)
        }
        var rawWarp: CameraWarp?
        if plane.pip == nil, let motion = clip.stabilization, motion.sourceFile == clip.fileName, let warp = motion.warp(at:sourceTime) {
            rawWarp = warp
            image = cameraWarp(image, warp:warp, bounds:sourceBounds)
        }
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
        let sourceToCanvas = flipSource.concatenating(transform).concatenating(flipCanvas)
        var subjectTransform = sourceToCanvas
        image = image.transformed(by: sourceToCanvas)
        if let placement = cropPlacement {
            // 키프레임/전환이 적용되기 전에 물리적으로 잘라내므로 잘린 픽셀이 다시 보이지 않습니다.
            let cropBounds = CGRect(x: placement.minX, y: bounds.height - placement.maxY,
                                    width: placement.width, height: placement.height)
            image = image.cropped(to: cropBounds)
        }
        if plane.pip == nil {
            if let motion = clip.stabilization, motion.enabled != false, motion.strength > 0, motion.sourceFile == clip.fileName {
                let correction = motion.correction(at: sourceTime)
                let a = CGPoint.zero.applying(sourceToCanvas)
                let b = CGPoint(x: correction.x * sourceBounds.width,
                                y: correction.y * sourceBounds.height).applying(sourceToCanvas)
                let extent = image.extent
                let factor = CGFloat(max(1, motion.zoom))
                if extent.width > 0, extent.height > 0 {
                    let dx = min(extent.width * (factor - 1) / 2, max(-extent.width * (factor - 1) / 2, b.x - a.x))
                    let dy = min(extent.height * (factor - 1) / 2, max(-extent.height * (factor - 1) / 2, b.y - a.y))
                    let sign: Double = sourceToCanvas.a * sourceToCanvas.d - sourceToCanvas.b * sourceToCanvas.c < 0 ? -1 : 1
                    let angle = CGFloat(motion.rotation(at: sourceTime) * sign)
                    let c = abs(cos(angle)), s = abs(sin(angle))
                    // Fit the inverse-rotated viewport, including translation, inside the crop.
                    let fitX = (c * extent.width + s * extent.height + 2 * (c * abs(dx) + s * abs(dy))) / extent.width
                    let fitY = (s * extent.width + c * extent.height + 2 * (s * abs(dx) + c * abs(dy))) / extent.height
                    let zoom = max(factor, max(fitX, fitY))
                    let adjust = CGAffineTransform(translationX: -extent.midX, y: -extent.midY)
                        .concatenating(CGAffineTransform(rotationAngle: angle))
                        .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
                        .concatenating(CGAffineTransform(translationX: extent.midX + dx, y: extent.midY + dy))
                    image = image.transformed(by: adjust).cropped(to: extent)
                    subjectTransform = subjectTransform.concatenating(adjust)
                }
            }
            if let analysis = clip.subjectReframe, analysis.sourceFile == clip.fileName {
                let subject = analysis.center(at: sourceTime).map {
                    let point = rawWarp?.mapped($0) ?? $0
                    return CGPoint(x: point.x * sourceBounds.width, y: point.y * sourceBounds.height).applying(subjectTransform)
                } ?? CGPoint(x: image.extent.midX, y: image.extent.midY)
                image = subjectFill(image, subject: subject, bounds: bounds)
            }
        }
        if let mode = plane.clip.automaticCutout {
            image = cutout?(image, mode, cutoutQuality) ?? AutomaticCutoutRenderer.apply(image, mode: mode, quality: cutoutQuality)
        }
        return image
    }

    private static let rowCorrectionKernel = CIWarpKernel(source: """
    kernel vec2 rowCorrection(float width, float height, float dx, float dy) {
        vec2 p = destCoord();
        float t = clamp(p.y / height,0.0,1.0);
        float shape = 1.0-(2.0*t-1.0)*(2.0*t-1.0);
        return p - vec2(dx*width,dy*height)*shape;
    }
    """)

    static func cameraWarp(_ input: CIImage, warp: CameraWarp, bounds: CGRect) -> CIImage {
        guard bounds.width>0,bounds.height>0 else { return input }
        var output = input
        if warp.row != .zero, let kernel = rowCorrectionKernel {
            let margin = max(abs(warp.row.x*bounds.width),abs(warp.row.y*bounds.height)) + 2
            if let corrected = kernel.apply(extent:bounds,roiCallback:{ _, rect in rect.insetBy(dx:-margin,dy:-margin) },
                image:output.clampedToExtent(),arguments:[bounds.width,bounds.height,warp.row.x,warp.row.y]) {
                output = corrected.cropped(to:bounds)
            }
        }
        let p = warp.targetCorners.map { CIVector(x:bounds.minX+$0.x*bounds.width,y:bounds.minY+$0.y*bounds.height) }
        return output.applyingFilter("CIPerspectiveTransform",parameters:[
            "inputBottomLeft":p[0],"inputBottomRight":p[1],"inputTopRight":p[2],"inputTopLeft":p[3]
        ]).cropped(to:bounds)
    }

    static func trackedMosaic(_ image: CIImage, analysis: SubjectMotionAnalysis, file: String, time: Double) -> CIImage {
        let extent = image.extent
        if let tracks = analysis.mosaicTracks {
            let coverage = analysis.sourceFile == file ? tracks.coverage(at:time) : MosaicCoverage(regions:[],uncertain:true)
            return renderMosaic(image, coverage:coverage)
        }
        let boxes = analysis.sourceFile == file ? analysis.privacyBoxes(at: time) : nil
        // 빈 배열은 연속 검출로 확인한 얼굴 없는 구간, nil은 보호가 필요한 분석 실패.
        if boxes?.isEmpty == true { return image }
        let padding = CGFloat(max(0.2, analysis.padding))
        let regions = boxes?.map { box in
            CGRect(x: extent.minX + box.minX * extent.width, y: extent.minY + box.minY * extent.height,
                   width: box.width * extent.width, height: box.height * extent.height)
                .insetBy(dx: -box.width * extent.width * padding, dy: -box.height * extent.height * padding)
                .intersection(extent)
        } ?? [extent]
        let valid = regions.filter { !$0.isNull && !$0.isEmpty }
        var result = image
        for region in valid.isEmpty ? [extent] : valid {
            let size = max(16, min(region.width, region.height) * CGFloat(max(0.3, analysis.strength)) / 3)
            let obscured = analysis.blur
                ? image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: size * 1.6])
                : image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: size])
            result = obscured.cropped(to: region).composited(over: result)
        }
        return result.cropped(to: extent)
    }

    // 새 모자이크 편집과 재생/내보내기가 동일한 원본 좌표 및 픽셀 처리 경로를 사용합니다.
    static func renderMosaic(_ image: CIImage, coverage: MosaicCoverage, protectUncertain: Bool = true) -> CIImage {
        let extent=image.extent
        guard extent.width>0,extent.height>0 else{return image}
        var result=image
        if coverage.uncertain && protectUncertain {
            // 실패 구간은 약한 블러가 아닌 강한 전체 픽셀 보호. 원본을 그대로 반환하지 않습니다.
            let scale=max(16,min(extent.width,extent.height)*0.10)
            return image.applyingFilter("CIPixellate",parameters:[kCIInputScaleKey:scale]).cropped(to:extent)
        }
        func pixels(_ box: CGRect) -> CGRect {
            CGRect(x: extent.minX + box.minX * extent.width, y: extent.minY + box.minY * extent.height,
                   width: box.width * extent.width, height: box.height * extent.height)
        }
        for item in coverage.regions {
            guard let paddedBox=item.paddedBox,let footprint=item.footprint else {continue}
            let style=item.appearance
            let padded=pixels(paddedBox),maskBounds=pixels(footprint)
            let region=maskBounds.intersection(extent)
            guard !region.isNull && !region.isEmpty else {continue}
            let strength=CGFloat(min(1,max(0.3,style.strength.isFinite ? style.strength:0.9)))
            // Strength changes pixel/blur scale only, never the spatial mask.
            let scale=max(min(extent.width,extent.height)*0.012,min(padded.width,padded.height)*strength/2.5)
            let obscured=style.blur ? image.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:scale*2])
                : image.applyingFilter("CIPixellate",parameters:[kCIInputScaleKey:scale])
            if style.ellipse {
                let rx=maskBounds.width/2,ry=maskBounds.height/2
                let gradient=CIFilter(name:"CIRadialGradient",parameters:[
                    "inputCenter":CIVector(x:0,y:0),"inputRadius0":0.999,"inputRadius1":1.0,
                    "inputColor0":CIColor(red:1,green:1,blue:1),"inputColor1":CIColor(red:0,green:0,blue:0)
                ])?.outputImage
                guard let gradient else {result=obscured.cropped(to:region).composited(over:result);continue}
                let mask=gradient.transformed(by:CGAffineTransform(scaleX:rx,y:ry))
                    .transformed(by:CGAffineTransform(translationX:maskBounds.midX,y:maskBounds.midY)).cropped(to:region)
                let blended=obscured.cropped(to:region).applyingFilter("CIBlendWithMask",parameters:[
                    kCIInputBackgroundImageKey:result.cropped(to:region),kCIInputMaskImageKey:mask
                ])
                result=blended.cropped(to:region).composited(over:result)
            } else {
                result=obscured.cropped(to:region).composited(over:result)
            }
        }
        return result.cropped(to:extent)
    }

    private static func subjectFill(_ image: CIImage, subject: CGPoint, bounds: CGRect) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, bounds.width > 0, bounds.height > 0 else { return image }
        let factor = max(bounds.width / extent.width, bounds.height / extent.height)
        let scaled = extent.applying(CGAffineTransform(scaleX: factor, y: factor))
        let x = min(bounds.minX - scaled.minX, max(bounds.maxX - scaled.maxX, bounds.midX - subject.x * factor))
        let y = min(bounds.minY - scaled.minY, max(bounds.maxY - scaled.maxY, bounds.midY - subject.y * factor))
        return image.transformed(by: CGAffineTransform(scaleX: factor, y: factor)
            .concatenating(CGAffineTransform(translationX: x, y: y))).cropped(to: bounds)
    }

    static func coverImage(_ source: CIImage, plane: FramePlane, bounds: CGRect, time: Double? = nil,
                           cutout: ((CIImage, String, AutomaticCutoutRenderer.Quality) -> CIImage)? = nil) -> CIImage {
        mainImage(source, plane: plane, time: time ?? plane.start, bounds: bounds, colorOverrides: [:], canvasOverrides: [:],
                  cutoutQuality: .cover, cutout: cutout)
    }

    private static func mainImage(_ source: CIImage, plane: FramePlane, time: Double, bounds: CGRect,
                                  colorOverrides: [UUID: ResolvedPreviewColor], canvasOverrides: [UUID: EditClip],
                                  motionPreviewTime: Double? = nil,
                                  cutoutQuality: AutomaticCutoutRenderer.Quality = .playback,
                                  cutout: ((CIImage, String, AutomaticCutoutRenderer.Quality) -> CIImage)? = nil) -> CIImage {
        let clip = canvasOverrides[plane.clip.id] ?? plane.clip
        let motionTime = canvasOverrides[plane.clip.id] != nil ? (motionPreviewTime ?? time) : time
        let motion = clip.visualMotion(at: plane.effectLocalTime ?? max(0,motionTime-plane.start))
        var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides, motionPreviewTime: motionPreviewTime,
                                  evaluatedPose: motion, cutoutQuality: cutoutQuality, cutout: cutout)
        if let sourceMask = animatedMask(plane: plane, clip: clip, pip: nil, tracks: clip.mainMotion ?? VisualMotionTracks(), value: motion), image.extent.width > 0, image.extent.height > 0 {
            let box = image.extent
            let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: box.width/sourceMask.extent.width,
                                                                    y: box.height/sourceMask.extent.height)
                .concatenating(CGAffineTransform(translationX: box.minX, y: box.minY)))
            image = image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: box), kCIInputMaskImageKey: mask
            ]).cropped(to: box)
        }
        // 정적 캔버스 배치와 색 보정 뒤에 메인 영상 모션을 적용합니다.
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

    // 모션/필터 없는 구간에서도 방향과 배치, 검은 배경, 색공간 및 PIP/자막 합성은 유지합니다.
    static func plainMainImage(_ source: CIImage, plane: FramePlane, bounds: CGRect) -> CIImage {
        let image = normalize(source, to: plane.sourceSize)
        let flipSource = CGAffineTransform(translationX: 0, y: image.extent.height).scaledBy(x: 1, y: -1)
        let flipCanvas = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
        return image.transformed(by: flipSource.concatenating(plane.transform).concatenating(flipCanvas))
            .composited(over: CIImage(color: .black).cropped(to: bounds)).cropped(to: bounds)
    }

    // 그룹 내부 전환이 끝난 합성 영상에 전체 효과와 그룹 좌표 모션을 적용한다.
    // 자막/PIP는 독립 타임라인이므로 그룹 스타일의 영향을 받지 않는다.
    static func compoundImage(_ source: CIImage, span: CompoundRenderSpan, time: Double, bounds: CGRect) -> CIImage {
        let progress = span.progress(at: time)
        let style = span.appearance
        guard !style.isEmpty else { return source }
        var output = source
        if let effect = style.effect {
            let window = style.effectWindow
            let duration = span.duration / max(0.000001, window.upperBound-window.lowerBound)
            let time = (window.lowerBound + progress*(window.upperBound-window.lowerBound))*duration
            output = VideoEffectRenderer.apply(effect, image: output, bounds: bounds,
                time: time, duration: duration, intensity: style.intensity, timelineTime: time, camcorder: style.camcorder)
        }
        if !style.motion.isEmpty || style.baseMotion != nil {
            var pose = style.value(at: progress)
            pose.scale = min(8,max(0.05,pose.scale))
            pose.opacity = min(1,max(0,pose.opacity))
            output = output.transformed(by: MainVisualMotion.objectTransform(pose, box: bounds,
                center: CGPoint(x: bounds.minX + pose.position.x*bounds.width,
                                y: bounds.minY + (1-pose.position.y)*bounds.height), baseScale: 1))
            if pose.opacity < 1 {
                output = output.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0,y: 0,z: 0,w: pose.opacity)])
            }
            output = output.composited(over: CIImage(color: .black).cropped(to: bounds))
        }
        return output.cropped(to: bounds)
    }

    static func render(scene: FrameInstruction, time: Double, bounds: CGRect,
                       colorOverrides: [UUID: ResolvedPreviewColor] = [:], canvasOverrides: [UUID: EditClip] = [:], pipOverrides: [UUID: VideoLayer] = [:], motionPreviewTime: Double? = nil, sourceImage: (FramePlane) -> CIImage?) throws -> CIImage {
        guard let main = scene.mainPlane,
              let mainFrame = sourceImage(main) else {
            throw CompositionError.missingCompositionFrame(time)
        }
        var output: CIImage
        if let plain = scene.plainMain, colorOverrides[main.clip.id] == nil, canvasOverrides[main.clip.id] == nil {
            output = plainMainImage(mainFrame, plane: plain, bounds: bounds)
        } else {
            output = mainImage(mainFrame, plane: main, time: time, bounds: bounds,
                               colorOverrides: colorOverrides, canvasOverrides: canvasOverrides, motionPreviewTime:motionPreviewTime)
        }
        func overriddenSpan(_ span: CompoundRenderSpan?, clip: EditClip) -> CompoundRenderSpan? {
            guard let span else { return nil }
            guard let override = canvasOverrides[clip.id] else { return span }
            return CompoundRenderSpan(id: span.id, start: span.start, duration: span.duration,
                appearance: override.compoundAppearance ?? CompoundAppearance())
        }
        let mainCompound = overriddenSpan(scene.mainCompound, clip: main.clip)
        let compoundTime = motionPreviewTime ?? time
        if let transition = scene.transition {
            let otherCompound = overriddenSpan(scene.otherCompound, clip: transition.other.clip)
            var other = mainImage(CIImage(cgImage: try transition.heldFrame.image()), plane: transition.other, time: time, bounds: bounds,
                                  colorOverrides: colorOverrides, canvasOverrides: canvasOverrides)
            let shared = mainCompound != nil && mainCompound?.id == otherCompound?.id
            if !shared {
                if let span = mainCompound { output = compoundImage(output, span: span, time: compoundTime, bounds: bounds) }
                if let span = otherCompound { other = compoundImage(other, span: span, time: compoundTime, bounds: bounds) }
            }
            output = TransitionRenderer.render(transition.kind,
                from: transition.primaryIsIncoming ? other : output,
                to: transition.primaryIsIncoming ? output : other,
                bounds: bounds, progress: transition.progress(at: time))
            if shared, let span = mainCompound { output = compoundImage(output, span: span, time: compoundTime, bounds: bounds) }
        } else if let span = mainCompound {
            output = compoundImage(output, span: span, time: compoundTime, bounds: bounds)
        }
        // PIP/자막/스티커는 전환된 메인 영상 위에 그대로 합성합니다.
        for plane in scene.pipPlanes {
            guard let originalPIP = plane.pip, let source = sourceImage(plane) else { continue }
            let pip = pipOverrides[originalPIP.id] ?? originalPIP
            var image = preparedImage(source, plane: plane, time: time, bounds: bounds,
                                      colorOverrides: colorOverrides, canvasOverrides: canvasOverrides,
                                      motionPreviewTime: motionPreviewTime, pipOverride: pip)
            let box = image.extent
            let normalized = CGPoint(x: box.midX / bounds.width, y: 1 - box.midY / bounds.height)
            let transformTime = pipOverrides[pip.id] != nil ? (motionPreviewTime ?? time) : time
            // The original plane already includes the original static scale.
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
            let pose = pip.motionValue(at: transformTime, position: fallback)
            let pos = pose.position
            if let sourceMask = animatedMask(plane: plane, clip: pip.clip, pip: pip, tracks: pip.visualTracks, value: pose), box.width > 0, box.height > 0 {
                let maskBox: CGRect
                if pip.maskShape == nil && pip.circleMask == true {
                    let side = min(box.width, box.height)
                    maskBox = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
                } else { maskBox = box }
                let mask = sourceMask.transformed(by: CGAffineTransform(scaleX: maskBox.width / sourceMask.extent.width, y: maskBox.height / sourceMask.extent.height)
                    .concatenating(CGAffineTransform(translationX: maskBox.minX, y: maskBox.minY)))
                image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage.empty()]).cropped(to: box)
            }
            image = image.transformed(by: MainVisualMotion.objectTransform(pose, box: box,
                center: CGPoint(x:pos.x*bounds.width,y:(1-pos.y)*bounds.height), baseScale: originalPIP.safeScale))
            if pose.opacity < 1 {
                let alpha = CGFloat(pose.opacity)
                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
            }
            if let filter = AdvancedBlendMode.filter(pip.blendMode) {
                output = image.applyingFilter(filter, parameters: [kCIInputBackgroundImageKey: output]).cropped(to: bounds)
            } else {
                output = image.composited(over: output).cropped(to: bounds)
            }
        }
        for art in scene.artwork.at(time) {
            let item = art.overlay
            let interval = item.interval(duration: scene.duration)
            guard time >= interval.lowerBound && time < interval.upperBound else { continue }
            let pose = item.motionValue(at: time)
            let pos = pose.position
            let sourceImage: CIImage
            if let frame = try art.animatedFrame(at: time - interval.lowerBound) {
                let raw = CIImage(cgImage: frame)
                let target = item.size(in: bounds.size)
                let factor = min(target.width / max(1, raw.extent.width), target.height / max(1, raw.extent.height))
                sourceImage = raw.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            } else { sourceImage = try art.image(at: time, pose: pose) }
            let animation = OverlayAnimationState.value(for: item, time: time, duration: scene.duration)
            let imageBounds = sourceImage.extent
            var image = sourceImage.transformed(by: MainVisualMotion.objectTransform(pose, box: imageBounds,
                center: CGPoint(x:(pos.x+animation.x)*bounds.width,y:(1-pos.y-animation.y)*bounds.height),
                baseScale: item.artworkBaseScale, animationScale: animation.scale, animationRotation: animation.rotation))
            let opacity = pose.opacity * animation.opacity
            if opacity < 1 {
                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
            }
            output = image.composited(over: output).cropped(to: bounds)
        }
        return output.cropped(to: bounds)
    }
}
