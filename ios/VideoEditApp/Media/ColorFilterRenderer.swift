import Foundation
import CoreImage
import AVFoundation

// 실제 영상 합성과 공통 샘플 썸네일이 같은 색상 처리 순서를 공유합니다.
enum ColorFilterRenderer {
    private static let dimension = 24
    private static let cubes: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private static func clamp(_ value: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
        min(high, max(low, value.isFinite ? value : low))
    }

    // 100개의 프리셋은 각각 명시적으로 설계한 서로 다른 색보정 레시피입니다.
    // LUT를 한 번만 계산하고 실제 영상 프레임마다 Core Image로 적용합니다.
    static func cube(for entry: ColorFilterCatalog.Entry) -> CubeLUT? {
        guard let p = entry.recipe else { return nil }
        let key = entry.id as NSString
        if let data = cubes.object(forKey: key) { return CubeLUT(dimension: dimension, data: data as Data) }
        var values: [Float] = []
        values.reserveCapacity(dimension * dimension * dimension * 4)
        let maxIndex = Double(dimension - 1)
        let exposure = pow(2.0, p.exposure)
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            let red = Double(r) / maxIndex, green = Double(g) / maxIndex, blue = Double(b) / maxIndex
            let luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            let middle = 4 * luma * (1 - luma)
            let shadow = (1 - luma) * (1 - luma)
            let light = luma * luma
            func channel(_ x: Double, tint: Double) -> Float {
                var value = (luma + (x - luma) * p.saturation) * exposure
                value = (value - 0.5) * p.contrast + 0.5
                value += tint
                value = clamp(value)
                // 하이라이트 롤오프와 매트 블랙은 급격한 클리핑을 줄입니다.
                value -= p.shoulder * pow(value, 3) * 0.45
                value = p.matte + value * (1 - p.matte)
                return Float(clamp(value))
            }
            let warm = p.warmth * (0.35 + middle * 0.65)
            let magenta = p.tint * (0.35 + middle * 0.65)
            let split = p.split * 0.38
            values.append(channel(red, tint: warm + magenta * 0.5 + split * (light - shadow)))
            values.append(channel(green, tint: -magenta * 0.75 + split * shadow * 0.7))
            values.append(channel(blue, tint: -warm + magenta * 0.5 + split * (shadow - light)))
            values.append(1)
        } } }
        let data = values.withUnsafeBytes { Data($0) }
        cubes.setObject(data as NSData, forKey: key, cost: data.count)
        return CubeLUT(dimension: dimension, data: data)
    }

    private static func blend(_ original: CIImage, _ filtered: CIImage, amount: Double, bounds: CGRect) -> CIImage {
        let value = clamp(amount)
        if value <= 0 { return original }
        let result = filtered.cropped(to: bounds)
        guard !result.extent.isEmpty, !result.extent.isNull else { return original }
        if value >= 1 { return result }
        return original.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: result, kCIInputTimeKey: value
        ]).cropped(to: bounds)
    }

    private static let wheelCubes: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>(); cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    // 밝기 범위마다 다른 색상 이동을 주는 3D LUT. 무채색 중심은 중립입니다.
    static func wheelCube(_ settings: AdvancedColorGrade) -> CubeLUT? {
        guard settings.hasWheel else { return nil }
        let wheels = [settings.shadows, settings.midtones, settings.highlights]
        let key = wheels.map { "\($0.x),\($0.y)" }.joined(separator: "|") as NSString
        let n = 24
        if let data = wheelCubes.object(forKey: key) { return CubeLUT(dimension: n, data: data as Data) }
        let colors: [(Double, Double, Double)] = wheels.map { wheel in
            let x = clamp(wheel.x, -1, 1), y = clamp(wheel.y, -1, 1)
            // 표준 색상환의 우측 빨강, 위쪽 노랑/초록, 좌측 청록, 아래쪽 파랑.
            return (x, -0.5 * x + 0.866 * y, -0.5 * x - 0.866 * y)
        }
        var values: [Float] = []; values.reserveCapacity(n*n*n*4)
        for bz in 0..<n { for gy in 0..<n { for rx in 0..<n {
            let r = Double(rx) / Double(n-1), g = Double(gy) / Double(n-1), b = Double(bz) / Double(n-1)
            let luma = 0.2126*r + 0.7152*g + 0.0722*b
            let weights = [pow(1-luma, 2), 4*luma*(1-luma), pow(luma, 2)]
            let soft = 0.16
            var dr: Double = 0, dg: Double = 0, db: Double = 0
            for i in 0..<3 {
                dr += colors[i].0 * weights[i]
                dg += colors[i].1 * weights[i]
                db += colors[i].2 * weights[i]
            }
            values.append(contentsOf: [Float(clamp(r+dr*soft)), Float(clamp(g+dg*soft)), Float(clamp(b+db*soft)), 1])
        } } }
        let data = values.withUnsafeBytes { Data($0) }
        wheelCubes.setObject(data as NSData, forKey: key, cost: data.count)
        return CubeLUT(dimension: n, data: data)
    }

    static func render(_ grade: ClipColorGrade, image source: CIImage, bounds: CGRect,
                       lut: CubeLUT? = nil, hslData: Data? = nil, curveData: Data? = nil) -> CIImage {
        var image = source
        if let id = grade.tintFilter, let entry = ColorFilterCatalog.byID[id],
           (grade.filterIntensity ?? 1) > 0 {
            let filtered: CIImage?
            if let legacy = entry.legacyFilter { filtered = image.applyingFilter(legacy) }
            else if let cube = cube(for: entry) {
                filtered = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": cube.dimension, "inputCubeData": cube.data])
            } else { filtered = nil }
            if let filtered { image = blend(image, filtered, amount: grade.filterIntensity ?? 1, bounds: bounds) }
        }
        if let lut {
            let filtered = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": lut.dimension, "inputCubeData": lut.data])
            image = blend(image, filtered, amount: grade.lutIntensity ?? 1, bounds: bounds)
        }
        if let data = hslData {
            image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": data])
        }
        if let data = curveData {
            image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": data])
        }
        if grade.brightness != nil || grade.contrast != nil || grade.saturation != nil {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: clamp(grade.brightness ?? 0, -0.5, 0.5),
                kCIInputContrastKey: clamp(grade.contrast ?? 1, 0, 2),
                kCIInputSaturationKey: clamp(grade.saturation ?? 1, 0, 2)
            ])
        }
        if let value = grade.exposure {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: clamp(value, -2, 2)])
        }
        if let value = grade.warmth {
            image = image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 6500 + clamp(value, -1, 1) * 2500, y: 0)])
        }
        if let value = grade.hue {
            image = image.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: clamp(value, -1, 1) * Double.pi])
        }
        if grade.highlights != nil || grade.shadows != nil {
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": clamp(grade.highlights ?? 1),
                "inputShadowAmount": clamp(grade.shadows ?? 0)
            ])
        }
        if let value = grade.sharpness {
            image = image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: clamp(value, 0, 2)])
        }
        if let value = grade.vignetteAmount {
            image = image.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: clamp(value, 0, 2), kCIInputRadiusKey: max(bounds.width, bounds.height) * 0.7
            ])
        }
        if let advanced = grade.advancedColor {
            if let cube = wheelCube(advanced) {
                image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": cube.dimension, "inputCubeData": cube.data])
            }
            let vibrance = clamp(advanced.vibrance, -1, 1)
            if abs(vibrance) > 0.0001 {
                image = image.applyingFilter("CIVibrance", parameters: ["inputAmount": vibrance])
            }
            let haze = clamp(advanced.dehaze)
            if haze > 0.0001 {
                // 대비/검정점 보정으로 저대비의 안개 느낌을 줄입니다.
                image = image.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1 + 0.42 * haze,
                                                                            kCIInputBrightnessKey: -0.035 * haze,
                                                                            kCIInputSaturationKey: 1 + 0.09 * haze])
            }
            let grain = clamp(advanced.grain)
            if grain > 0.0001, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
                let mono = noise.cropped(to: bounds).applyingFilter("CIColorControls", parameters: [
                    kCIInputSaturationKey: 0, kCIInputContrastKey: 0.5
                ])
                let textured = mono.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: image])
                image = blend(image, textured, amount: grain * 0.45, bounds: bounds)
            }
        }
        return image.cropped(to: bounds)
    }
}

struct ColorFrameHistogram: Sendable {
    let red: [Int]
    let green: [Int]
    let blue: [Int]
    let luminance: [Int]
    // 64x64 density grids for real decoded-source SDR scopes.
    var lumaWaveform: [Int] = []
    var vectorscope: [Int] = []

    static func measure(_ image: CGImage) -> ColorFrameHistogram? {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var red = [Int](repeating: 0, count: 64), green = red, blue = red, luma = red
        var waveform = [Int](repeating: 0, count: side * side)
        var vector = waveform
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2])
            red[r / 4] += 1; green[g / 4] += 1; blue[b / 4] += 1
            let y = Int(0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b))
            luma[min(63, max(0, y / 4))] += 1
            let x = (i / 4) % side, level = min(63, max(0, y / 4))
            waveform[level * side + x] += 1
            let cb = (Double(b) - Double(y)) / (255 * 1.8556)
            let cr = (Double(r) - Double(y)) / (255 * 1.5748)
            let vx = min(63, max(0, Int((cb + 0.5) * 63)))
            let vy = min(63, max(0, Int((cr + 0.5) * 63)))
            vector[vy * side + vx] += 1
        }
        return ColorFrameHistogram(red: red, green: green, blue: blue, luminance: luma, lumaWaveform: waveform, vectorscope: vector)
    }

    func percentile(_ q: Double) -> Double {
        let total = luminance.reduce(0, +)
        guard total > 0 else { return 0.5 }
        let target = max(1, Int(Double(total) * min(1, max(0, q))))
        var sum = 0
        for index in luminance.indices {
            sum += luminance[index]
            if sum >= target { return (Double(index) + 0.5) / Double(luminance.count) }
        }
        return 1
    }

    var automaticExposure: Double { min(0.7, max(-0.7, log2(0.48 / max(0.08, percentile(0.5))))) }
    var automaticContrast: Double { min(1.18, max(0.96, 1 + (0.75 - (percentile(0.95) - percentile(0.05))) * 0.25)) }
}

// ST 2084 EOTF와 BT.2100 HLG 기준 디스플레이(1000 nit) 계산.
// Y′ 자체에 EOTF를 적용하지 않고 BT.2020 비상수 휘도 Y′CbCr을 RGB′로 복원한다.
enum HDRSignalMath {
    static func pqNits(_ signal:Double)->Double {
        let m1=2610.0/16384,m2=2523.0/32,c1=3424.0/4096,c2=2413.0/128,c3=2392.0/128
        let p=pow(min(1,max(0,signal)),1/m2)
        return 10000*pow(max(0,p-c1)/max(1e-12,c2-c3*p),1/m1)
    }
    static func inverseHLG(_ signal:Double)->Double {
        let x=min(1,max(0,signal)), a=0.17883277,b=0.28466892,c=0.55991073
        return x<=0.5 ? x*x/3 : (exp((x-c)/a)+b)/12
    }
    static func luminance(y:Int,cb:Int,cr:Int,mode:ExportColorMode)->Double {
        let l=Double(y-64)/876, u=Double(cb-512)/896,v=Double(cr-512)/896
        let r=l+1.4746*v,g=l-0.164553*u-0.571353*v,b=l+1.8814*u
        if mode == .hdrPQ { return 0.2627*pqNits(r)+0.6780*pqNits(g)+0.0593*pqNits(b) }
        if mode == .hdrHLG {
            let scene=0.2627*inverseHLG(r)+0.6780*inverseHLG(g)+0.0593*inverseHLG(b)
            return 1000*pow(max(0,scene),1.2)
        }
        return 0
    }
}

// 실제 10비트 코드값과 BT.2020 PQ/HLG 신호 기반 휘도 스코프.
struct HDRSourceScopes: Sendable {
    let waveform: [Int]
    let vectorscope: [Int]
    var nitsWaveform:[Int]? = nil
    var peakNits:Double? = nil
    var averageNits:Double? = nil
    var mode:ExportColorMode? = nil

    static func measure(_ buffer: CVPixelBuffer, mode:ExportColorMode? = nil) -> Self? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(buffer) == 2,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let uvWidth = CVPixelBufferGetWidthOfPlane(buffer, 1), uvHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        guard width > 0, height > 0, uvWidth > 0, uvHeight > 0 else { return nil }
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        var wave = [Int](repeating: 0, count: 4096), vector = wave, nits = wave
        var peak = 0.0,total = 0.0
        // Bound the cost to 128x128 sampling regardless of source resolution.
        for row in 0..<128 {
            let y = min(height-1, row * height / 128)
            let yLine = yBase.advanced(by: y * yStride).assumingMemoryBound(to: UInt16.self)
            let uvLine = uvBase.advanced(by: min(uvHeight-1,y/2) * uvStride).assumingMemoryBound(to: UInt16.self)
            for column in 0..<128 {
                let x = min(width-1, column * width / 128)
                let luma = Int(yLine[x] >> 6)
                let uv = min(uvWidth-1, x/2) * 2
                let cb = Int(uvLine[uv] >> 6), cr = Int(uvLine[uv+1] >> 6)
                wave[(luma / 16) * 64 + column/2] += 1
                vector[(cr / 16) * 64 + cb/16] += 1
                if let mode, mode.isHDR {
                    let value = HDRSignalMath.luminance(y:luma,cb:cb,cr:cr,mode:mode)
                    let level = min(63,max(0,Int(log10(1+value)/log10(10001)*63)))
                    nits[level*64+column/2] += 1
                    peak=max(peak,value);total+=value
                }
            }
        }
        return Self(waveform:wave,vectorscope:vector,nitsWaveform:mode?.isHDR == true ? nits : nil,
                    peakNits:mode?.isHDR == true ? peak : nil,averageNits:mode?.isHDR == true ? total/16384 : nil,mode:mode)
    }
}

struct ColorThumbnailSource: @unchecked Sendable {
    let key: String
    let frame: CGImage
    let histogram: ColorFrameHistogram?
    var sourceColorTags: [String] = []
    var hdrScopes: HDRSourceScopes?
    var hdrSignalMode: ExportColorMode? {
        guard sourceColorTags.contains(kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String),
              sourceColorTags.contains(kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String) else { return nil }
        if sourceColorTags.contains(kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) { return .hdrPQ }
        if sourceColorTags.contains(kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) { return .hdrHLG }
        return nil
    }
    var isHDR: Bool { sourceColorTags.contains(kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) || sourceColorTags.contains(kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) }

    init(key: String, frame: CGImage) {
        self.key = key; self.frame = frame
        histogram = ColorFrameHistogram.measure(frame)
    }
}

struct PreviewColorOverride {
    let grade: ClipColorGrade
    let lutURL: URL?
}

struct ResolvedPreviewColor {
    let grade: ClipColorGrade
    let lut: CubeLUT?
    let hsl: Data?
    let curve: Data?

    init(_ override: PreviewColorOverride) throws {
        grade = override.grade
        lut = try override.lutURL.map { try CubeLUT.parse(Data(contentsOf: $0)) }
        hsl = grade.hslAdjustments?.cube()
        curve = grade.rgbCurves?.cube()
    }
}

// 원본 프레임을 재사용하며 작은 정지 썸네일만 메모리에 보관합니다.
actor ColorFilterThumbnailCache {
    static let shared = ColorFilterThumbnailCache()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let cache = NSCache<NSString, CGImage>()
    private let rawCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>(); cache.countLimit = 6
        return cache
    }()

    private var colorTags: [URL: [String]] = [:]
    private var hdrScopes: [String: HDRSourceScopes] = [:]

    private func withScopes(_ input: ColorThumbnailSource, asset: AVURLAsset, time: CMTime) async -> ColorThumbnailSource {
        var source = input
        guard source.isHDR else { return source }
        if let cached = hdrScopes[source.key] { source.hdrScopes = cached; return source }
        guard !Task.isCancelled, let track = (try? await asset.loadTracks(withMediaType: .video))?.first,
              let range = try? await track.load(.timeRange), let reader = try? AVAssetReader(asset: asset) else { return source }
        let start = CMTimeMaximum(range.start, CMTimeMinimum(time, range.end - CMTime(value: 1, timescale: 120)))
        reader.timeRange = CMTimeRange(start: start, duration: CMTimeMinimum(range.end - start, CMTime(value: 1, timescale: 5)))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return source }
        reader.add(output)
        guard reader.startReading() else { return source }
        defer { reader.cancelReading() }
        if let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample),
           let scopes = HDRSourceScopes.measure(buffer,mode: source.hdrSignalMode), !Task.isCancelled {
            if hdrScopes.count >= 6 { hdrScopes.removeAll() }
            hdrScopes[source.key] = scopes
            source.hdrScopes = scopes
        }
        return source
    }

    func sourceFrame(url: URL, seconds: Double) async throws -> ColorThumbnailSource {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        let key = "\(url.path)|\(time.value)"
        let asset = AVURLAsset(url: url)
        let tags: [String]
        if let cached = colorTags[url] { tags = cached } else {
            let track = (try? await asset.loadTracks(withMediaType: .video))?.first
            var formats: [CMFormatDescription] = []
            if let track { formats = (try? await track.load(.formatDescriptions)) ?? [] }
            tags = formats.first.map { description in
                [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction,
                 kCMFormatDescriptionExtension_YCbCrMatrix].compactMap { key in
                    CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
                }
            } ?? []
            if colorTags.count >= 32 { colorTags.removeAll() }
            colorTags[url] = tags
        }
        if let cached = rawCache.object(forKey: key as NSString) {
            var source = ColorThumbnailSource(key: key, frame: cached); source.sourceColorTags = tags; return await withScopes(source, asset: asset, time: time)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 300, height: 300)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 15)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 15)
        let image = try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            let (frame, _) = try await generator.image(at: time)
            return frame
        }, onCancel: { generator.cancelAllCGImageGeneration() })
        try Task.checkCancellation()
        rawCache.setObject(image, forKey: key as NSString)
        var source = ColorThumbnailSource(key: key, frame: image); source.sourceColorTags = tags; return await withScopes(source, asset: asset, time: time)
    }

    init() { cache.totalCostLimit = 18 * 1024 * 1024; cache.countLimit = 140 }

    func thumbnail(key: String, grade: ClipColorGrade, lutURL: URL? = nil, source: ColorThumbnailSource? = nil) async throws -> CGImage {
        let cacheKey = ((source?.key ?? "sample") + "|" + key) as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let frame: CGImage
        if let source { frame = source.frame }
        else {
            let original = try await VideoEffectSampleCache.shared.preview(kind: "none", animated: false)
            guard let first = original.frames.first else { throw CocoaError(.fileReadCorruptFile) }
            frame = first
        }
        try Task.checkCancellation()
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let result = try autoreleasepool {
            let source = CIImage(cgImage: frame)
            let lut = try lutURL.map { try CubeLUT.parse(Data(contentsOf: $0)) }
            let result = ColorFilterRenderer.render(grade, image: source, bounds: source.extent, lut: lut,
                                                     hslData: grade.hslAdjustments?.cube(), curveData: grade.rgbCurves?.cube())
            guard let cg = context.createCGImage(result, from: source.extent) else { throw CocoaError(.fileReadCorruptFile) }
            return cg
        }
        try Task.checkCancellation()
        cache.setObject(result, forKey: cacheKey, cost: result.bytesPerRow * result.height)
        return result
    }
}
