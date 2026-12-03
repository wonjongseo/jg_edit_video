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
enum ExportVideoCodec: String, CaseIterable, Identifiable {
    case h264, hevc
    var id: String { rawValue }
    var title: String { self == .h264 ? "H.264" : "HEVC (H.265)" }
    var avCodec: AVVideoCodecType { self == .h264 ? .h264 : .hevc }
    var mediaSubtype: FourCharCode { self == .h264 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC }
}
enum ExportColorMode: String, CaseIterable, Identifiable {
    case sdr, hdrHLG
    var id: String { rawValue }
    var title: String { self == .sdr ? "SDR (Rec.709)" : "HDR HLG (10-bit)" }
}
struct ExportVideoSettings: Equatable {
    var codec: ExportVideoCodec = .h264
    var color: ExportColorMode = .sdr
    // nil은 자동 품질입니다. 직접 선택은 Mbps 단위의 목표 평균 비트레이트입니다.
    var megabitsPerSecond: Int? = nil
    static let bitrates = [1, 2, 4, 6, 8, 12, 16, 24, 32, 48, 64, 80, 100, 120, 160]
    var isValid: Bool {
        (color != .hdrHLG || codec == .hevc) &&
            (megabitsPerSecond.map { Self.bitrates.contains($0) } ?? true)
    }
    var usesCustomEncoder: Bool { codec == .hevc || megabitsPerSecond != nil || color == .hdrHLG }

    func targetBitrate(size: CGSize, frameRate: Int) -> Int {
        if let megabitsPerSecond, Self.bitrates.contains(megabitsPerSecond) { return megabitsPerSecond * 1_000_000 }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, frameRate > 0 else { return 1_000_000 }
        let factor = codec == .hevc ? (color == .hdrHLG ? 0.095 : 0.075) : 0.12
        return Int(min(160_000_000, max(1_000_000, Double(size.width * size.height) * Double(frameRate) * factor)))
    }

    func estimatedBytes(duration: Double, size: CGSize, frameRate: Int) -> Int64? {
        guard duration.isFinite, duration > 0, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0, frameRate > 0 else { return nil }
        let amount = duration * Double(targetBitrate(size: size, frameRate: frameRate) + 192_000) / 8
        guard amount.isFinite, amount > 0, amount < Double(Int64.max) else { return nil }
        return Int64(amount.rounded(.up))
    }
}
