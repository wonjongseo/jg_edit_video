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
        case .cannotCreateTrack: AppString.couldNotCreateAVideoOrAudioTrack.localized
        case .exportFailed: AppString.videoExportFailed.localized
        case .unsupportedQuality(let quality): AppString.thisDeviceDoesNotSupportValueMp4ExportChooseAnotherResolution.format( quality)
        case .noClips: AppString.noVideoClipsToExport.localized
        case .invalidTargetSize: AppString.noSupportedBitrateFitsTheTargetSizeAdjustTheTargetSize.localized
        case .unsupportedVideoSettings: AppString.thisDeviceCouldNotEncodeTheSelectedCodecHdrOrBitrateChangeTh_75ee0b.localized
        case .unsupportedFrameRate: AppString.unsupportedFrameRate.localized
        case .rasterStorageFailed: AppString.couldNotPrepareTemporaryCompositionImagesCheckStorageAndTryAgain.localized
        case .insufficientDiskSpace: AppString.notEnoughTemporaryStorageForExport.localized
        case .backgroundInterrupted: AppString.exportStoppedBecauseBackgroundTimeExpiredKeepTheAppOpenAndRetry.localized
        case .outputSettingsMismatch: AppString.outputResolutionFrameRateDurationCodecOrColorSettingsDoNotMa_d62621.localized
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
        case .missingMedia(let file): AppString.originalVideoFileNotFoundValue.format( file)
        case .noVideoTrack(let file): AppString.cannotReadVideoTrackValue.format( file)
        case .invalidClipRange(let file): AppString.clipStartEndLiesOutsideTheOriginalVideoValue.format( file)
        case .invalidDimensions(let file): AppString.cannotReadVideoDimensionsValue.format( file)
        case .invalidAudioRange(let label): AppString.cannotReadAudioRangeValue.format( label)
        case .missingCompositionFrame(let time): AppString.couldNotReadTheOriginalVideoFrameRequiredForEffectsValueS.format( time)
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
