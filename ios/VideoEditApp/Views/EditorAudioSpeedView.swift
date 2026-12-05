import SwiftUI
import UIKit
import AVKit
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

struct AudioSpeedSettings: View {
    @Environment(\.locale) private var frameDisplayLocale
    let draft: AudioSpeedDraft
    let maximumDuration: Double
    let setRate: (Double) -> Void

    private var fits: Bool { draft.fits(maximumDuration: maximumDuration) }
    private var rates: [Double] { [0.25, 0.5, 1, 1.5, 2] }

    var body: some View {
        let _ = frameDisplayLocale
        VStack(alignment: .leading, spacing: 12) {
            Text(AppString.currentValueValue.format( draft.originalRate))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            EditorRateControls(rate: draft.rate, range: 0.25...2, presets: rates, change: setRate)
            HStack(spacing: 12) {
                durationCell(AppString.lengthBeforeChange.rawValue, seconds: draft.originalDuration)
                Image(systemName: "arrow.right").foregroundStyle(AppTheme.secondaryText)
                durationCell(AppString.estimatedNewLength.rawValue, seconds: draft.proposedDuration)
            }
            if !fits {
                Label(AppString.cannotOverlapTheNextClipOrTheEndOfTheVideoIncreaseSpeedOrMak_f29051.localized,
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Color.orange)
            } else {
                Text(AppString.changesApplyOnConfirmationUntilThenPlaybackRemainsAtTheOrigi_370650.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }

        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    private func durationCell(_ title: String, seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(FrameLocalization.text(title)).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            Text(AppString.valueS_ea3f2f.format( seconds))
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 8))
    }
}
