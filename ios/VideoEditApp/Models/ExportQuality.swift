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
