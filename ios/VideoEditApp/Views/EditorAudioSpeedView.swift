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
            Text(FrameLocalization.format("현재 적용값 %.2f×", draft.originalRate))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            EditorRateControls(rate: draft.rate, range: 0.25...2, presets: rates, change: setRate)
            HStack(spacing: 12) {
                durationCell("변경 전 길이", seconds: draft.originalDuration)
                Image(systemName: "arrow.right").foregroundStyle(AppTheme.secondaryText)
                durationCell("변경 후 예상 길이", seconds: draft.proposedDuration)
            }
            if !fits {
                Label(FrameLocalization.text("다음 클립 또는 영상 끝과 겹쳐 적용할 수 없어요. 속도를 높이거나 먼저 공간을 확보해 주세요."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Color.orange)
            } else {
                Text(FrameLocalization.text("체크 버튼을 누르면 적용됩니다. 그 전에는 원래 속도로 재생되고 뒤로 가면 변경이 취소됩니다."))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }

        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    private func durationCell(_ title: String, seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(FrameLocalization.text(title)).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            Text(FrameLocalization.format("%.2f초", seconds))
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 8))
    }
}
