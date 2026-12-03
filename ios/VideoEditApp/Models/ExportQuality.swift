import Foundation
import CoreMedia
import AVFoundation

enum ExportQuality: String, CaseIterable, Identifiable {
    case p480, p720, p1080, p2K, p4K
    var id: String { rawValue }
    var title: String {
        switch self { case .p480: "480p"; case .p720: "720p"; case .p1080: "1080p"; case .p2K: "2K"; case .p4K: "4K" }
    }
    var presetName: String {
        switch self {
        case .p480, .p720: AVAssetExportPreset1280x720
        case .p1080: AVAssetExportPreset1920x1080
        case .p2K, .p4K: AVAssetExportPreset3840x2160
        }
    }

    var longEdge: Int {
        switch self {
        case .p480: 854
        case .p720: 1280
        case .p1080: 1920
        case .p2K: 2048
        case .p4K: 3840
        }
    }
}

// 역재생 파생 파일은 원본 비율을 유지하며 선택한 긴 변과 프레임 속도를 사용합니다.
struct ReverseVideoSettings: Equatable {
    var quality: ExportQuality? = nil
    var frameRate: Int = 0 // 0: 원본
    static let frameRates = [0, 24, 25, 30, 50, 60]

    func outputSize(for source: CGSize) -> CGSize? {
        guard source.width.isFinite, source.height.isFinite, source.width > 0, source.height > 0 else { return nil }
        let edge = max(source.width, source.height)
        let factor = quality.map { CGFloat($0.longEdge) / edge } ?? 1
        // H.264의 짝수 치수. 비율 오차는 최대 1픽셀씩입니다.
        func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded(.down) * 2) }
        return CGSize(width: even(source.width * factor), height: even(source.height * factor))
    }

    func outputFPS(sourceFPS: Double) -> Double? {
        guard Self.frameRates.contains(frameRate) else { return nil }
        let value = frameRate == 0 ? sourceFPS : Double(frameRate)
        return value.isFinite && value > 0 && value <= 240 ? value : nil
    }

    // 실패한 조합보다 작은 설정을 제안할 뿐, 사용자 확인 전에는 실행하지 않습니다.
    func retrySuggestion(source: CGSize, sourceFPS: Double) -> Self {
        let edge = quality.map { CGFloat($0.longEdge) } ?? max(source.width, source.height)
        let smallerQuality = ExportQuality.allCases.last { CGFloat($0.longEdge) < edge - 0.5 } ?? quality
        let fps = outputFPS(sourceFPS: sourceFPS) ?? max(0,sourceFPS)
        let smallerFPS = Self.frameRates.last { $0 > 0 && Double($0) < fps - 0.5 } ?? (frameRate == 0 && fps <= 0 ? 30 : frameRate)
        return Self(quality: smallerQuality, frameRate: smallerFPS)
    }
}

// 내보내기 옵션은 실제 인코더 설정과 결과 검사에 함께 사용합니다.
enum ExportVideoCodec: String, CaseIterable, Identifiable, Sendable {
    case h264, hevc
    var id: String { rawValue }
    var title: String { self == .h264 ? "H.264" : "HEVC (H.265)" }
    var avCodec: AVVideoCodecType { self == .h264 ? .h264 : .hevc }
    var mediaSubtype: FourCharCode { self == .h264 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC }
}
enum ExportColorMode: String, CaseIterable, Identifiable, Sendable {
    case sdr, hdrHLG
    var id: String { rawValue }
    var title: String { self == .sdr ? "SDR (Rec.709)" : "HDR HLG (10-bit)" }
}

// 내보내기 품질은 해상도/FPS와 독립된 비트레이트 정책. 기존 직접 지정 API도 보존한다.
enum ExportCompressionMode: String, CaseIterable, Identifiable, Sendable {
    case original, economy, balanced, high, manual, targetSize
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: "원본 기준"
        case .economy: "용량 절약"
        case .balanced: "균형 (추천)"
        case .high: "고화질"
        case .manual: "사용자 지정"
        case .targetSize: "목표 파일 크기"
        }
    }
}

struct ExportVideoSettings: Equatable, Sendable {
    var codec: ExportVideoCodec = .h264
    var color: ExportColorMode = .sdr
    var megabitsPerSecond: Double? = nil
    var mode: ExportCompressionMode = .balanced
    var targetMegabytes: Double? = nil
    static let minimumBitrate = 100_000
    static let maximumBitrate = 160_000_000
    static let bitrates: [Double] = [0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 80, 100, 120, 160]
    var isValid: Bool {
        guard color != .hdrHLG || codec == .hevc else { return false }
        if let rate = megabitsPerSecond, !rate.isFinite || rate < 0.1 || rate > 160 { return false }
        if mode == .manual && megabitsPerSecond == nil { return false }
        if mode == .targetSize {
            guard let targetMegabytes, targetMegabytes.isFinite, targetMegabytes > 0, targetMegabytes <= 1_000_000 else { return false }
        }
        return true
    }

    // 메타데이터가 없는 경우에만 사용하는 보수적 일반 참조값. 실제 원본 분석을 우선한다.
    func fallbackBitrate(size: CGSize, fps: Double) -> Double {
        let factor = codec == .hevc ? (color == .hdrHLG ? 0.07 : 0.045) : 0.075
        return max(Double(Self.minimumBitrate), Double(size.width * size.height) * fps * factor)
    }

    // 기존 API 호출/테스트 호환. 새 export/estimate는 동일한 ExportPlan에서 실제 확정 비트레이트를 사용한다.
    func targetBitrate(size: CGSize, frameRate: Int) -> Int {
        if let rate = megabitsPerSecond, rate.isFinite, (0.1...160).contains(rate) { return Int((rate * 1_000_000).rounded()) }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, frameRate > 0 else { return Self.minimumBitrate }
        return Int(min(Double(Self.maximumBitrate), fallbackBitrate(size: size, fps: Double(frameRate))))
    }

    func estimatedBytes(duration: Double, size: CGSize, frameRate: Int) -> Int64? {
        guard duration.isFinite, duration > 0, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0, frameRate > 0 else { return nil }
        return ExportPlan.bytes(duration: duration, videoBitrate: targetBitrate(size: size, frameRate: frameRate), audioBitrate: 192_000, overhead: 0)
    }
}

// 화면의 원본 비율과 실제 합성 치수를 동일한 함수에서 계산한다.
enum ExportGeometry {
    static func size(source: CGSize, rotation: Double, canvas: String?, quality: ExportQuality?) -> CGSize? {
        guard source.width.isFinite, source.height.isFinite, source.width > 0, source.height > 0,
              rotation.isFinite else { return nil }
        let bounds = CGRect(origin: .zero, size: source)
            .applying(CGAffineTransform(rotationAngle: CGFloat(rotation) * .pi / 180)).standardized
        let aspect = CGFloat(CanvasAspectRatio.value(canvas) ?? Double(bounds.width / bounds.height))
        let edge = quality.map { CGFloat($0.longEdge) } ?? max(bounds.width, bounds.height)
        guard aspect.isFinite, aspect > 0, edge.isFinite, edge > 0, edge <= 16_384 else { return nil }
        let raw = aspect >= 1 ? CGSize(width: edge, height: edge / aspect) : CGSize(width: edge * aspect, height: edge)
        func even(_ d: CGFloat) -> CGFloat { max(2, CGFloat(Int(d.rounded()) & ~1)) }
        return CGSize(width: even(raw.width), height: even(raw.height))
    }
}

struct ExportSourceSample: Equatable, Sendable {
    let size: CGSize
    let fps: Double?
    let videoBitrate: Double?
    let audioBitrate: Double?
    let codec: ExportVideoCodec?
    let color: ExportColorMode?
    let duration: Double
    let still: Bool
    let pip: Bool

    func rate(for settings: ExportVideoSettings, outputSize: CGSize, outputFPS: Double) -> Double {
        let fallback = settings.fallbackBitrate(size: outputSize, fps: outputFPS)
        if still { return max(Double(ExportVideoSettings.minimumBitrate), fallback * 0.18) }
        guard let videoBitrate, videoBitrate.isFinite, videoBitrate > 0 else { return fallback }
        // 원본과 같은 정보량을 기준으로, 축소/FPS 감소는 완만히 반영. 업스케일로 bitrate를 증폭하지 않는다.
        let pixels = Double(size.width * size.height)
        let areaScale = pixels > 0 && pixels.isFinite ? min(1, Double(outputSize.width * outputSize.height) / pixels) : 1
        let fpsScale = fps.map { $0 > 0 && $0.isFinite ? min(1, outputFPS / $0) : 1 } ?? 1
        let codecScale: Double = codec == .h264 && settings.codec == .hevc ? 0.72 :
            (codec == .hevc && settings.codec == .h264 ? 1.25 : 1)
        let geometry = settings.mode == .original ? 1 : pow(areaScale, 0.65) * pow(fpsScale, 0.65)
        return videoBitrate * codecScale * geometry
    }
}

enum ExportSourceTransfer: Equatable, Sendable { case none, copyMP4, remuxMP4 }

struct ExportSourceAnalysis: Sendable {
    let projectID: UUID
    let firstSize: CGSize
    let firstRotation: Double
    let sourceFPS: Double?
    let sourceCodec: ExportVideoCodec?
    let sourceColor: ExportColorMode?
    let samples: [ExportSourceSample]
    let hasAudio: Bool
    let audioReference: Double?
    let sourceBytes: Int64?
    let sourceCount: Int
    let duration: Double
    let originalURL: URL?
    let originalTransfer: ExportSourceTransfer
    let originalDuration: Double?
    let originalFileBytes: Int64?
    let incompleteBitrate: Bool
}

struct ExportPlan: Equatable, Sendable {
    let size: CGSize
    let fps: Double
    let frameDuration: CMTime
    let duration: Double
    let videoBitrate: Int
    let audioBitrate: Int
    let estimatedBytes: Int64
    let sourceBytes: Int64?
    let transfer: ExportSourceTransfer
    let sourceURL: URL?
    let targetBytes: Int64?
    let expandsResolution: Bool

    static func bytes(duration: Double, videoBitrate: Int, audioBitrate: Int, overhead: Double = 0.02) -> Int64? {
        let amount = duration * (Double(videoBitrate) + Double(audioBitrate)) / 8 * (1 + overhead)
        guard duration.isFinite, duration > 0, amount.isFinite, amount > 0, amount < Double(Int64.max) else { return nil }
        return Int64(amount.rounded(.up))
    }

    static func frameTime(fps: Double) -> CMTime? {
        guard fps.isFinite, fps >= 1, fps <= 240 else { return nil }
        // 23.976/29.97/59.94 등 표준 분수 FPS는 정확한 timebase로 유지.
        for nominal in [24, 30, 60, 120, 240] {
            let ntsc = Double(nominal) * 1000 / 1001
            if abs(fps - ntsc) < 0.005 { return CMTime(value: 1001, timescale: Int32(nominal * 1000)) }
        }
        if abs(fps - fps.rounded()) < 0.005 { return CMTime(value: 1, timescale: Int32(fps.rounded())) }
        return CMTime(seconds: 1 / fps, preferredTimescale: 600_000)
    }

    static func make(analysis: ExportSourceAnalysis, canvas: String?, quality: ExportQuality?, frameRate: Int,
                     settings: ExportVideoSettings, actualDuration: Double? = nil, actualHasAudio: Bool? = nil) throws -> ExportPlan {
        guard settings.isValid, let size = ExportGeometry.size(source: analysis.firstSize, rotation: analysis.firstRotation,
                                                               canvas: canvas, quality: quality) else { throw ExportError.unsupportedVideoSettings }
        let requestedFPS: Double? = frameRate == 0 ? analysis.sourceFPS : Double(frameRate)
        guard [0, 24, 25, 30, 50, 60].contains(frameRate),
              let requested = requestedFPS, let frameDuration = frameTime(fps: requested),
              frameDuration.seconds.isFinite, frameDuration.seconds > 0 else { throw ExportError.unsupportedFrameRate }
        let fps = 1 / frameDuration.seconds
        let duration = actualDuration ?? analysis.duration
        guard duration.isFinite, duration > 0 else { throw ExportError.noClips }
        let hasAudio = actualHasAudio ?? analysis.hasAudio
        let originalChoice = settings.megabitsPerSecond == nil && (settings.mode == .original || settings.mode == .balanced)
        let sameGeometry = abs(size.width - analysis.firstSize.width) < 0.01 && abs(size.height - analysis.firstSize.height) < 0.01
        let sameFPS = analysis.sourceFPS.map { abs($0 - fps) < 0.05 } ?? false
        let canTransfer = originalChoice && sameGeometry && sameFPS && settings.codec == analysis.sourceCodec &&
            settings.color == analysis.sourceColor && analysis.originalTransfer != .none && analysis.originalURL != nil
        let rotated = CGRect(origin: .zero, size: analysis.firstSize)
            .applying(CGAffineTransform(rotationAngle: CGFloat(analysis.firstRotation) * .pi / 180)).standardized.size
        let expands = size.width > rotated.width + 1 || size.height > rotated.height + 1
        if canTransfer, let count = analysis.originalFileBytes, let originalDuration = analysis.originalDuration, count > 0 {
            let sample = analysis.samples.first
            let rate = Int(min(Double(Int.max / 2), max(0, sample?.videoBitrate ?? 0)))
            let audio = Int(min(Double(Int.max / 2), max(0, sample?.audioBitrate ?? 0)))
            return ExportPlan(size: size, fps: fps, frameDuration: frameDuration, duration: originalDuration,
                videoBitrate: rate, audioBitrate: audio, estimatedBytes: count, sourceBytes: analysis.sourceBytes,
                transfer: analysis.originalTransfer, sourceURL: analysis.originalURL, targetBytes: nil, expandsResolution: expands)
        }

        // 실제 길이로 가중 평균. PIP는 전체 화면 원본과 같은 비트레이트를 무조건 더하지 않는다.
        let main = analysis.samples.filter { !$0.pip && $0.duration.isFinite && $0.duration > 0 }
        let totalWeight = main.reduce(0.0) { $0 + $1.duration }
        let weighted = main.reduce(0.0) { $0 + $1.duration * $1.rate(for: settings, outputSize: size, outputFPS: fps) }
        let extra = analysis.samples.filter { $0.pip && $0.duration.isFinite && $0.duration > 0 }.reduce(0.0) {
            $0 + min(duration, $1.duration) / duration * $1.rate(for: settings, outputSize: size, outputFPS: fps) * 0.25
        }
        var video = (totalWeight > 0 ? weighted / totalWeight : settings.fallbackBitrate(size: size, fps: fps)) + extra
        var audio: Int = 0
        if hasAudio {
            let reference = analysis.audioReference ?? 128_000
            let ceiling = (settings.mode == .high || settings.mode == .original) ? 192_000.0 : (settings.mode == .economy || settings.mode == .targetSize ? 96_000.0 : 128_000.0)
            audio = Int(max(48_000, min(ceiling, reference)).rounded())
            // AAC 인코더에는 통상 지원하는 discrete 비트레이트를 적용.
            audio = [48_000, 64_000, 96_000, 128_000, 160_000, 192_000].last(where: { $0 <= audio }) ?? 48_000
        }
        var target: Int64?
        if settings.mode == .targetSize {
            guard let mb = settings.targetMegabytes else { throw ExportError.invalidTargetSize }
            let limit = mb * 1_000_000
            guard limit.isFinite, limit > 0, limit < Double(Int64.max) else { throw ExportError.invalidTargetSize }
            let targetLimit = Int64(limit.rounded(.down))
            target = targetLimit
            video = (Double(targetLimit) * 8 / duration / 1.02) - Double(audio)
            guard video.isFinite, video >= Double(ExportVideoSettings.minimumBitrate),
                  video <= Double(ExportVideoSettings.maximumBitrate) else { throw ExportError.invalidTargetSize }
        } else if let rate = settings.megabitsPerSecond {
            video = rate * 1_000_000
        } else {
            if settings.mode == .economy { video *= 0.65 }
            if settings.mode == .high { video *= 1.5 }
            // 단일 원본·같은 코덱/SDR·새 미디어 없음에서는 균형 모드가 원본 총 크기를
            // 무의미하게 초과하지 않도록 전체 비트레이트 예산(오디오/컨테이너 포함)을 제한.
            if settings.mode == .balanced && analysis.originalURL != nil,
               settings.codec == analysis.sourceCodec, settings.color == analysis.sourceColor,
               let source = analysis.originalFileBytes, let sourceDuration = analysis.originalDuration, sourceDuration > 0 {
                let budget = Double(source) * 8 / sourceDuration / 1.02 - Double(audio)
                if budget >= Double(ExportVideoSettings.minimumBitrate) { video = min(video, budget) }
            }
        }
        guard video.isFinite else { throw ExportError.unsupportedVideoSettings }
        let bitrate = Int(max(Double(ExportVideoSettings.minimumBitrate), min(Double(ExportVideoSettings.maximumBitrate), video)).rounded(.down))
        guard let estimate = bytes(duration: duration, videoBitrate: bitrate, audioBitrate: audio) else { throw ExportError.unsupportedVideoSettings }
        return ExportPlan(size: size, fps: fps, frameDuration: frameDuration, duration: duration, videoBitrate: bitrate,
            audioBitrate: audio, estimatedBytes: estimate, sourceBytes: analysis.sourceBytes, transfer: .none, sourceURL: nil,
            targetBytes: target, expandsResolution: expands)
    }
}
