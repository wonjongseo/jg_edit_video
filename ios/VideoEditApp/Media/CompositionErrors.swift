import AVFoundation
import CoreImage
import UIKit

enum ExportError: LocalizedError {
    case cannotCreateTrack
    case exportFailed
    case unsupportedQuality(String)
    case noClips
    case unsupportedFrameRate
    case invalidTargetSize
    case unsupportedVideoSettings
    case outputSettingsMismatch
    case rasterStorageFailed
    case insufficientDiskSpace
    case backgroundInterrupted

    var errorDescription: String? {
        switch self {
        case .cannotCreateTrack: FrameLocalization.text("영상 또는 오디오 트랙을 만들지 못했습니다.")
        case .exportFailed: FrameLocalization.text("영상 내보내기에 실패했습니다.")
        case .unsupportedQuality(let quality): FrameLocalization.format("이 기기에서 %@ MP4 출력을 지원하지 않습니다. 다른 해상도를 선택해 주세요.", quality)
        case .noClips: FrameLocalization.text("내보낼 영상 클립이 없습니다.")
        case .invalidTargetSize: FrameLocalization.text("목표 용량에 맞는 비트레이트를 설정할 수 없습니다. 목표 용량을 조정해 주세요.")
        case .unsupportedVideoSettings: FrameLocalization.text("선택한 코덱, HDR 또는 비트레이트를 이 기기에서 인코딩하지 못했습니다. 설정을 변경해 다시 시도해 주세요.")
        case .unsupportedFrameRate: FrameLocalization.text("지원하지 않는 프레임 속도입니다.")
        case .rasterStorageFailed: FrameLocalization.text("합성용 임시 이미지를 준비하지 못했습니다. 저장 공간을 확인하고 다시 시도하세요.")
        case .insufficientDiskSpace: FrameLocalization.text("내보내기에 필요한 임시 저장 공간이 부족합니다.")
        case .backgroundInterrupted: FrameLocalization.text("백그라운드 실행 시간이 종료되어 내보내기를 중단했습니다. 앱을 열어 두고 다시 시도해 주세요.")
        case .outputSettingsMismatch: FrameLocalization.text("출력 영상의 해상도, 프레임 속도, 길이, 코덱 또는 색상 설정이 일치하지 않습니다. 다시 시도해 주세요.")
        }
    }
}

enum CompositionError: LocalizedError {
    case missingMedia(String)
    case noVideoTrack(String)
    case invalidClipRange(String)
    case invalidDimensions(String)
    case invalidAudioRange(String)
    case missingCompositionFrame(Double)

    var errorDescription: String? {
        switch self {
        case .missingMedia(let file): FrameLocalization.format("원본 영상 파일을 찾을 수 없습니다: %@", file)
        case .noVideoTrack(let file): FrameLocalization.format("영상 트랙을 읽을 수 없습니다: %@", file)
        case .invalidClipRange(let file): FrameLocalization.format("클립의 시작/종료 구간이 원본 영상 범위를 벗어났습니다: %@", file)
        case .invalidDimensions(let file): FrameLocalization.format("영상 크기 정보를 읽을 수 없습니다: %@", file)
        case .invalidAudioRange(let label): FrameLocalization.format("오디오 구간을 읽을 수 없습니다: %@", label)
        case .missingCompositionFrame(let time): FrameLocalization.format("효과 합성에 필요한 원본 영상 프레임을 읽지 못했습니다 (%.2f초).", time)
        }
    }
}

 // AVFoundation -11800 같은 일반 오류의 실제 하위 원인을 보존합니다.
func compositionErrorDetails(_ error: Error) -> String {
    let first = error as NSError
    var current: NSError? = first
    var codes: [String] = []
    for _ in 0..<5 {
        guard let value = current else { break }
        codes.append("\(value.domain) \(value.code)")
        current = value.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return first.localizedDescription + "\n(" + codes.joined(separator: " → ") + ")"
}
