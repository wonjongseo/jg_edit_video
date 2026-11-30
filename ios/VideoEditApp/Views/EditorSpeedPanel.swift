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

// 배속 패널은 초안 값과 콜백만 받으며 프로젝트 상태를 직접 변경하지 않습니다.
struct EditorSpeedPanel: View {
    let draft: MainClipSpeedDraft
    let onRateChange: (Double) -> Void
    let onCurve: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("재생 속도").font(.system(size: 12, weight: .semibold))
                Text(String(format: "%.2f×", draft.rate))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
                Spacer(minLength: 2)
                Text(String(format: "%.2f초 → %.2f초", draft.originalDuration, draft.proposedDuration))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.75)
            }
            MainClipRateSlider(rate: draft.rate) { value in
                onRateChange(value)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach([0.25, 0.5, 1.0, 2.0, 3.0, 5.0, 10.0], id: \.self) { rate in
                        let selected = abs(draft.rate - rate) < 0.001
                        Button { onRateChange(rate) } label: {
                            Text(String(format: "%.3g×", rate))
                                .font(.system(size: 12, weight: .semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .padding(.horizontal, 3)
                                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                                .background(selected ? AppTheme.accent.opacity(0.16) : AppTheme.elevated,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.bottom, 8)
            }.scrollIndicators(.visible)
            HStack(alignment: .center, spacing: 10) {
                Text("체크를 누르면 속도가 적용됩니다.")
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    onCurve()
                } label: {
                    Label("속도 곡선", systemImage: "waveform.path")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(minHeight: 44).padding(.horizontal, 8)
                        .contentShape(Rectangle())
                }.foregroundStyle(AppTheme.accent).buttonStyle(.plain)
            }
        }.padding(.bottom, 8)
    }
}
