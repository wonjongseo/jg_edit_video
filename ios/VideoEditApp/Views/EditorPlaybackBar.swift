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

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    var playbackBar: some View {
        playbackControls()
    }

    // 일반 화면은 좌우 동일 폭으로 중앙 재생 버튼을 고정합니다.
    func playbackControls(precision: Bool = true, showKeyframe: Bool = true, extraDisabled: Bool = false, compact: Bool = false, showTimelineSettings: Bool = false) -> some View {
        Group {
            if showTimelineSettings {
                workspacePlaybackToolbar(precision: precision, extraDisabled: extraDisabled)
            } else {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: (playhead - timelineScopeStart).timeLabel).font(.system(size: EditorPlatformUI.label(13), weight: .semibold, design: .monospaced))
                        Text("/ " + ((detailPlaybackRange?.upperBound ?? editorDuration) - timelineScopeStart).timeLabel).font(.system(size: EditorPlatformUI.label(10), design: .monospaced))
                            .foregroundStyle(AppTheme.secondaryText)
                    }.lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(AppString.currentValueTotalValue_4b426b.format( String(describing: (playhead - timelineScopeStart).timeLabel), String(describing: timelineScopeDuration.timeLabel)))
                    playbackTransportButtons(precision: precision, extraDisabled: extraDisabled)
                    Group {
                        if showKeyframe { contextualKeyframeControl }
                    }.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }.buttonStyle(.plain).font(.system(size: EditorPlatformUI.label(14))).foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, showTimelineSettings ? 4 : 8)
            .padding(.vertical, showTimelineSettings ? 0 : (compact ? 0 : 2))
            .background(AppTheme.surface)
    }

    // 일반 편집의 세 영역은 별도 타입 경계에서 조립하고 시간은 중앙 버튼 아래에 항상 표시합니다.
    @inline(never) private func workspacePlaybackToolbar(precision: Bool, extraDisabled: Bool) -> AnyView {
        AnyView(GeometryReader { proxy in
            let layout = EditorCenteredTransportLayout(width: proxy.size.width, precision: precision,
                preferredButtonWidth: EditorAdaptiveLayout.workspaceTransportButtonHeight > 44 && proxy.size.width >= (precision ? 336 : 240) ? 48 : 44)
            workspacePlaybackToolbarContent(layout: layout, precision: precision, extraDisabled: extraDisabled)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        })
    }

    @inline(never) private func workspacePlaybackToolbarContent(layout: EditorCenteredTransportLayout,
                                                                precision: Bool, extraDisabled: Bool) -> AnyView {
        let height = EditorAdaptiveLayout.workspaceTransportButtonHeight
        let leading = workspacePlaybackLeading(layout: layout, height: height)
        let center = AnyView(playbackTransportButtons(precision: precision, extraDisabled: extraDisabled,
            buttonWidth: layout.transportButtonWidth, buttonHeight: height, emphasized: true))
        let trailing = workspacePlaybackTrailing(layout: layout, height: height)
        return AnyView(WorkspacePlaybackToolbarLayout(layout: layout, buttonHeight: height,
            leading: leading, center: center, trailing: trailing, time: AnyView(workspaceTimeDisplay)))
    }

    @inline(never) private func workspacePlaybackLeading(layout: EditorCenteredTransportLayout, height: CGFloat) -> AnyView {
        guard showWorkspaceKeyframeControl else { return AnyView(Color.clear) }
        return AnyView(workspaceKeyframeControl(buttonWidth: layout.historyButtonWidth, buttonHeight: height))
    }

    @inline(never) private func workspacePlaybackTrailing(layout: EditorCenteredTransportLayout, height: CGFloat) -> AnyView {
        let quickZoom = layout.showsQuickZoom && trackDrag == nil
        let buttonWidth = quickZoom ? layout.historyButtonWidth : min(height, layout.sideWidth)
        return AnyView(HStack(spacing: 0) {
            if let drag = trackDrag, drag.leading == nil,
               let row = studioTracks.first(where: { $0.id == drag.id }) {
                Text(verbatim: displayRange(row).lowerBound.timeLabel)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .accessibilityLabel(AppString.clipStart.localized)
            }
            Spacer(minLength: 0)
            if quickZoom { timelineZoomMenu(buttonWidth: buttonWidth, buttonHeight: height) }
            timelineSettingsMenu(showZoom: !quickZoom, buttonWidth: buttonWidth, buttonHeight: height)
        })
    }

    private var workspaceTimeDisplay: some View {
        HStack(spacing: 3) {
            Text(verbatim: (playhead - timelineScopeStart).timeLabel)
                .font(.system(size: EditorPlatformUI.label(11), weight: .semibold, design: .monospaced))
            Text(verbatim: "/ " + timelineScopeDuration.timeLabel)
                .font(.system(size: EditorPlatformUI.label(11), design: .monospaced))
                .foregroundStyle(AppTheme.secondaryText)
        }.lineLimit(1).minimumScaleFactor(0.65)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppString.currentValueTotalValue_4b426b.format((playhead - timelineScopeStart).timeLabel, timelineScopeDuration.timeLabel))
            .accessibilityIdentifier("editor.workspaceTimeDisplay")
    }

    func playbackTransportButtons(precision: Bool, extraDisabled: Bool, buttonWidth: CGFloat = 44,
                                  buttonHeight: CGFloat = 44, emphasized: Bool = false) -> some View {
        let iconSize = min(emphasized ? (buttonHeight > 44 ? 17 : 15) : EditorPlatformUI.label(14), max(1, buttonWidth * 0.65))
        let playSize = min(emphasized ? (buttonHeight > 44 ? 22 : 20) : EditorPlatformUI.label(17), max(1, buttonWidth * 0.65))
        let circle = min(buttonHeight > 44 ? 42 : 38, buttonWidth, buttonHeight)
        return HStack(spacing: 0) {
            if precision {
                Button { seek(to: max(detailPlaybackRange?.lowerBound ?? 0, playhead - 1.0 / 30.0), followCursorSelection: true) } label: {
                    Image(systemName: "backward.frame.fill")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(emphasized ? AppTheme.secondaryText : AppTheme.primaryText)
                        .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
                }.accessibilityLabel(AppString.previousFrame.localized).editorPointerHelp(AppString.previousFrame.rawValue)
            }
            Button { togglePlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                    .font(.system(size: playSize, weight: .semibold))
                    .frame(width: circle, height: circle)
                    .background(emphasized ? AppTheme.elevated : Color.clear, in: Circle())
                    .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
            }.accessibilityLabel(wantsPlayback ? AppString.pause_4f51c0.localized : AppString.play.localized).accessibilityIdentifier("editor.playPause")
                .editorPointerHelp(wantsPlayback ? AppString.pause_4f51c0.rawValue : AppString.play.rawValue)
            if precision {
                Button { seek(to: min(detailPlaybackRange?.upperBound ?? editorDuration, playhead + 1.0 / 30.0), followCursorSelection: true) } label: {
                    Image(systemName: "forward.frame.fill")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(emphasized ? AppTheme.secondaryText : AppTheme.primaryText)
                        .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
                }.accessibilityLabel(AppString.nextFrame.localized).editorPointerHelp(AppString.nextFrame.rawValue)
            }
        }.disabled(extraDisabled || previewLoading || previewError != nil || player.currentItem == nil || previewObjectDraft != nil)
    }

    func workspaceHistoryButtons(buttonWidth: CGFloat) -> some View {
        let blocked = previewObjectDraft != nil || advancedVisualDraft != nil || motionDraft != nil || audioTimelineTool == .keyframe || textMode || audioBusy || trimDragClipID != nil ||
            clipDragID != nil || trackDrag != nil || timelineHeldClip != nil || timelinePanTrim != nil ||
            importing || mainClipSpeedDraft != nil || mainClipRotationDraft != nil
        return HStack(spacing: 0) {
            Button { undo() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: buttonWidth, height: 44).contentShape(Rectangle())
            }.disabled(blocked || (history.isEmpty && motionDraft?.hasChanges != true))
                .opacity(blocked || history.isEmpty ? 0.35 : 1)
                .accessibilityLabel(AppString.undo_ce7064.localized).accessibilityIdentifier("editor.undo")
                .keyboardShortcut("z",modifiers:.command)
            Button { redo() } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: buttonWidth, height: 44).contentShape(Rectangle())
            }.disabled(blocked || redoHistory.isEmpty || motionDraft?.hasChanges == true)
                .opacity(blocked || redoHistory.isEmpty ? 0.35 : 1)
                .accessibilityLabel(AppString.redo_078c44.localized).accessibilityIdentifier("editor.redo")
                .keyboardShortcut("z",modifiers:[.command,.shift])
        }
    }

    // 일반 작업 공간의 시간축 관련 기능은 재생 제어 왼쪽에 고정합니다.
    var showWorkspaceKeyframeControl: Bool {
        hasContextualKeyframeControl && !compoundSelecting && advancedVisualDraft == nil && !overlayDraftMode && !showFullPreview &&
            !canvasMode && transitionDraft == nil && colorDraft == nil && effectDraft == nil && !audioMode &&
            motionDraft == nil && contextualOption == nil && !showLayerManagementPanel &&
            mainClipTool != .speed && mainClipTool != .rotation &&
            audioTimelineTool == nil
    }

    var workspaceKeyframeBlocked: Bool {
        !showWorkspaceKeyframeControl || audioBusy || importing || previewLoading || previewError != nil ||
            timelineHeldClip != nil || timelinePanTrim != nil || trackDrag != nil || trackRowDrag != nil ||
            trimDragClipID != nil || clipDragID != nil || scrubStart != nil ||
            previewObjectDraft != nil
    }

    @ViewBuilder
    func workspaceKeyframeControl(buttonWidth: CGFloat, buttonHeight: CGFloat = 44) -> some View {
        if let draft = contextualMotionDraft {
            let hasKey = draft.key(at: playhead, frameDuration: motionFrameDuration) != nil
            let canOpen = !workspaceKeyframeBlocked
            workspaceKeyframeButtons(hasKey: hasKey,
                canToggle: canOpen && draft.contains(playhead) && (hasKey || draft.panRange == nil),
                canOpen: canOpen, buttonWidth: buttonWidth, buttonHeight: buttonHeight,
                toggle: { toggleGeneralVisualKeyframe(); offerTutorialTip(.motion) },
                open: { beginMotionEditor(target: draft.target); offerTutorialTip(.motion) })
        } else if let cue = selectedAudioCue, cue.locked != true, let range = audioRange(cue) {
            let hasKey = range.keyframe(at: playhead, cue: cue, frameDuration: motionFrameDuration) != nil
            let canOpen = !workspaceKeyframeBlocked
            workspaceKeyframeButtons(hasKey: hasKey,
                canToggle: canOpen && playhead >= range.start && playhead <= range.end,
                canOpen: canOpen, buttonWidth: buttonWidth, buttonHeight: buttonHeight, toggle: {
                    pausePlayback()
                    updateAudioCue(cue.id) { $0.toggleTimelineKey(at: playhead, range: range, frameDuration: motionFrameDuration) }
                }, open: {
                    activeTool = .audio; inspectorOpen = true
                    toggleAudioTimelineTool(.keyframe)
                })
        }
    }

    func workspaceKeyframeButtons(hasKey: Bool, canToggle: Bool, canOpen: Bool, buttonWidth: CGFloat, buttonHeight: CGFloat,
                                  toggle: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        let iconSize = min(buttonHeight > 44 ? 20 : 18, max(1, buttonWidth * 0.65))
        return HStack(spacing: 0) {
            Button(action: toggle) {
                Image(systemName: hasKey ? "diamond.fill" : "diamond")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(hasKey ? AppTheme.accent : AppTheme.primaryText)
                    .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
            }.disabled(!canToggle).opacity(canToggle ? 1 : 0.35)
                .accessibilityLabel(hasKey ? AppString.deleteCurrentKeyframe.localized : AppString.addKeyframeAtCurrentPosition.localized)
                .accessibilityIdentifier("editor.workspaceKeyframe")
                .editorPointerHelp(hasKey ? AppString.deleteCurrentKeyframe.rawValue : AppString.addKeyframeAtCurrentPosition.rawValue)
                .tutorialHighlight(canToggle && !hasKey && tutorialHighlightsKeyframe, priority: 10)
                .accessibilityAction(named: Text(AppString.detailedKeyframeEditing.localized)) { if canOpen { open() } }
            Button(action: open) {
                WorkspaceKeyframeCurveIcon()
                    .stroke(AppTheme.primaryText, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                    .frame(width: iconSize, height: iconSize)
                    .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
            }.disabled(!canOpen).opacity(canOpen ? 1 : 0.35)
                .accessibilityLabel(AppString.detailedKeyframeEditing.localized)
                .accessibilityIdentifier("editor.workspaceKeyframeEdit")
                .editorPointerHelp(AppString.detailedKeyframeEditing.rawValue)
                .tutorialHighlight(canOpen && tutorialHighlightsKeyEditor)
        }.buttonStyle(.plain)
    }

    var hasContextualKeyframeControl: Bool {
        guard !showFullPreview, advancedVisualDraft == nil, !textMode else { return false }
        return contextualMotionDraft != nil || (!audioMode && motionDraft == nil && audioTimelineTool == nil &&
            selectedAudioCue.map { $0.locked != true && audioRange($0) != nil } == true)
    }

    @ViewBuilder
    var contextualKeyframeControl: some View {
        if !showFullPreview && advancedVisualDraft == nil && !textMode {
            if let contextual = contextualMotionDraft {
                contextualMotionButton(contextual)
            } else if !audioMode, motionDraft == nil, audioTimelineTool == nil,
                      let cue = selectedAudioCue, cue.locked != true {
                Button {
                    activeTool = .audio; inspectorOpen = true
                    toggleAudioTimelineTool(.keyframe)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "diamond").font(.system(size: 17, weight: .semibold))
                        Text(AppString.keyframes.localized).font(.system(size: 9, weight: .semibold))
                    }.frame(width: 54, height: 44)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain)
                    .disabled(audioBusy || previewLoading || previewError != nil || audioRange(cue) == nil)
                    .accessibilityLabel(AppString.openVolumeKeyframes.localized)
            }
        }
    }
}

// 곡선 양 끝의 키를 표시하는 벡터 아이콘. SF Symbols 버전이나 외부 이미지에 의존하지 않습니다.
struct WorkspaceKeyframeCurveIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        var path = Path()
        path.move(to: point(6.8, 19))
        path.addCurve(to: point(17.2, 5), control1: point(15, 19), control2: point(9, 5))
        for (x, y) in [(CGFloat(4.5), CGFloat(19)), (CGFloat(19.5), CGFloat(5))] {
            let radius = 2.2 * scale
            let center = point(x, y)
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }
        return path
    }
}

// 동일한 레이아웃을 실제 호스팅 회귀 테스트에서도 사용합니다.
struct WorkspacePlaybackToolbarLayout: View {
    let layout: EditorCenteredTransportLayout
    let buttonHeight: CGFloat
    let leading: AnyView
    let center: AnyView
    let trailing: AnyView
    let time: AnyView

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                leading.frame(width: layout.sideWidth, height: buttonHeight, alignment: .leading)
                center.frame(width: layout.centerWidth, height: buttonHeight)
                trailing.frame(width: layout.sideWidth, height: buttonHeight, alignment: .trailing)
            }
            time.frame(maxWidth: .infinity, alignment: .center)
                .frame(height: 16)
                .padding(.bottom, EditorAdaptiveLayout.workspaceTimeBottomPadding)
        }
    }
}
