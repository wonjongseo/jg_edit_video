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
    let draft: AudioSpeedDraft
    let maximumDuration: Double
    let setRate: (Double) -> Void

    private var fits: Bool { draft.fits(maximumDuration: maximumDuration) }
    private var rates: [Double] { [0.25, 0.5, 1, 1.5, 2] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("재생 속도").font(.system(size: 14, weight: .semibold))
                    Text(FrameLocalization.format("현재 적용값 %.2f×", draft.originalRate))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                Text(String(format: "%.2f×", draft.rate))
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .foregroundStyle(fits ? AppTheme.accent : Color.orange)
            }
            HStack(spacing: 5) {
                ForEach(rates, id: \.self) { value in
                    Button { setRate(value) } label: {
                        Text(String(format: "%.2g×", value))
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(abs(draft.rate - value) < 0.001 ? AppTheme.accentForeground : AppTheme.primaryText)
                            .background(abs(draft.rate - value) < 0.001 ? AppTheme.accent : AppTheme.background,
                                        in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
            Slider(value: Binding(get: { draft.rate }, set: setRate), in: 0.25...2, step: 0.05)
                .tint(AppTheme.accent).accessibilityLabel("재생 속도")
            HStack {
                Text("느리게")
                Spacer()
                Text("빠르게")
            }.font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            HStack(spacing: 12) {
                durationCell("변경 전 길이", seconds: draft.originalDuration)
                Image(systemName: "arrow.right").foregroundStyle(AppTheme.secondaryText)
                durationCell("변경 후 예상 길이", seconds: draft.proposedDuration)
            }
            if !fits {
                Label("다음 클립 또는 영상 끝과 겹쳐 적용할 수 없어요. 속도를 높이거나 먼저 공간을 확보해 주세요.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Color.orange)
            } else {
                Text("체크 버튼을 누르면 적용됩니다. 그 전에는 원래 속도로 재생되고 뒤로 가면 변경이 취소됩니다.")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            Button("변경 취소 · 초기값으로") { setRate(draft.originalRate) }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.accent)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    private func durationCell(_ title: String, seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title)).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            Text(FrameLocalization.format("%.2f초", seconds))
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 8))
    }
}
