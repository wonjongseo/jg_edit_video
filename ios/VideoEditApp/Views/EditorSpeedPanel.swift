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
    @Environment(\.locale) private var frameDisplayLocale
    let draft: MainClipSpeedDraft
    let onRateChange: (Double) -> Void
    let onCurve: () -> Void
    var tutorialCurveHighlight = false
    var tutorialRateTarget = false

    var body: some View {
        let _ = frameDisplayLocale
        VStack(spacing: 10) {
            EditorRateControls(rate: draft.rate, range: 0.1...10, presets: [0.1, 0.25, 0.5, 1, 2, 3, 5, 10], nonlinear: true, tutorialRateTarget: tutorialRateTarget, change: onRateChange)
            Text(AppString.valueSValueS.format( draft.originalDuration, draft.proposedDuration))
                .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
            HStack(alignment: .center, spacing: 10) {
                Text(AppString.confirmToApplySpeed.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    onCurve()
                } label: {
                    Label(AppString.speedCurve.localized, systemImage: "waveform.path")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(minHeight: 44).padding(.horizontal, 8)
                        .contentShape(Rectangle())
                }.foregroundStyle(AppTheme.accent).buttonStyle(.plain).tutorialHighlight(tutorialCurveHighlight)
            }
        }.padding(.bottom, 8)
    }
}


// 배속 값 입력·초기화·프리셋 배치를 공유합니다. 메인 영상의 비선형 매핑은 유지합니다.
struct EditorRateControls: View {
    @Environment(\.locale) private var frameDisplayLocale
    let rate: Double
    let range: ClosedRange<Double>
    let presets: [Double]
    var nonlinear = false
    var tutorialRateTarget = false
    let change: (Double) -> Void

    var body: some View {
        let _ = frameDisplayLocale
        VStack(spacing: EditorInlinePanelMetrics.controlSpacing) {
            if nonlinear {
                HStack {
                    Text(AppString.playbackSpeed.localized).font(.system(size: 13, weight: .medium))
                    Spacer()
                    EditorNumericValueButton(label: AppString.playbackSpeed.rawValue, value: rate, range: range,
                        format: "%.2f×", multiplier: 1, resetValue: 1, onChange: change)
                }
                MainClipRateSlider(rate: rate, onChange: change)
                    .tutorialHighlight(tutorialRateTarget, priority: 10)
            } else {
                EditorLayerValueSlider(title: AppString.playbackSpeed.rawValue, value: rate, range: range, step: 0.05,
                    format: "%.2f×", resetValue: 1, change: change)
                    .tutorialHighlight(tutorialRateTarget, priority: 10)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(presets, id: \.self) { preset in
                        let selected = abs(preset - rate) < 0.001
                        Button { change(preset) } label: {
                            Text(verbatim: String(format: "%.3g×", preset)).font(.system(size: 12, weight: .semibold))
                                .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 3)
                                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                                .background(selected ? AppTheme.accent.opacity(0.16) : AppTheme.elevated,
                                            in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }.scrollIndicators(.visible)
        }
    }
}
