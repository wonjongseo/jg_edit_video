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
                GeometryReader { proxy in
                    let layout = EditorCenteredTransportLayout(width: proxy.size.width, precision: precision)
                    let quickZoom = layout.sideWidth >= 88 && trackDrag == nil
                    let showKeys = showWorkspaceKeyframeControl
                    HStack(spacing: 0) {
                        HStack(spacing: 0) {
                            if showKeys {
                                workspaceKeyframeControl(buttonWidth: layout.historyButtonWidth)
                                    .frame(maxWidth: min(88, layout.sideWidth))
                            }
                            if !showKeys || layout.sideWidth >= 160 {
                                workspaceTimeDisplay.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Spacer(minLength: 0)
                        }.frame(width: layout.sideWidth, height: 44, alignment: .leading)
                        playbackTransportButtons(precision: precision, extraDisabled: extraDisabled, buttonWidth: layout.transportButtonWidth)
                            .frame(width: layout.centerWidth)
                        HStack(spacing: 0) {
                            if let drag = trackDrag, drag.leading == nil,
                               let row = studioTracks.first(where: { $0.id == drag.id }) {
                                Text(verbatim: displayRange(row).lowerBound.timeLabel)
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .lineLimit(1).minimumScaleFactor(0.65)
                                    .accessibilityLabel(AppString.clipStart.localized)
                            }
                            Spacer(minLength: 0)
                            if quickZoom { timelineZoomMenu }
                            timelineSettingsMenu(showZoom: !quickZoom)
                        }.frame(width: layout.sideWidth, alignment: .trailing)
                    }.frame(height: 44)
                }.frame(height: 44)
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
            .padding(.horizontal, showTimelineSettings ? 4 : 8).padding(.vertical, compact ? 0 : 2)
            .background(AppTheme.surface)
    }

    private var workspaceTimeDisplay: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: (playhead - timelineScopeStart).timeLabel)
                .font(.system(size: EditorPlatformUI.label(12), weight: .semibold, design: .monospaced))
            Text(verbatim: "/ " + timelineScopeDuration.timeLabel)
                .font(.system(size: EditorPlatformUI.label(10), design: .monospaced))
                .foregroundStyle(AppTheme.secondaryText)
        }.lineLimit(1).minimumScaleFactor(0.65)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppString.currentValueTotalValue_4b426b.format((playhead - timelineScopeStart).timeLabel, timelineScopeDuration.timeLabel))
    }

    func playbackTransportButtons(precision: Bool, extraDisabled: Bool, buttonWidth: CGFloat = 44) -> some View {
        HStack(spacing: 0) {
            if precision {
                Button { seek(to: max(detailPlaybackRange?.lowerBound ?? 0, playhead - 1.0 / 30.0), followCursorSelection: true) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: buttonWidth, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(AppString.previousFrame.localized).editorPointerHelp(AppString.previousFrame.rawValue)
            }
            Button { togglePlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                    .font(.system(size: EditorPlatformUI.label(17), weight: .semibold))
                    .frame(width: buttonWidth, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(wantsPlayback ? AppString.pause_4f51c0.localized : AppString.play.localized).accessibilityIdentifier("editor.playPause")
                .editorPointerHelp(wantsPlayback ? AppString.pause_4f51c0.rawValue : AppString.play.rawValue)
            if precision {
                Button { seek(to: min(detailPlaybackRange?.upperBound ?? editorDuration, playhead + 1.0 / 30.0), followCursorSelection: true) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: buttonWidth, height: 44).contentShape(Rectangle())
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
    func workspaceKeyframeControl(buttonWidth: CGFloat) -> some View {
        if let draft = contextualMotionDraft {
            let hasKey = draft.key(at: playhead, frameDuration: motionFrameDuration) != nil
            let canOpen = !workspaceKeyframeBlocked
            workspaceKeyframeButtons(hasKey: hasKey,
                canToggle: canOpen && draft.contains(playhead) && (hasKey || draft.panRange == nil),
                canOpen: canOpen, buttonWidth: buttonWidth,
                toggle: { toggleGeneralVisualKeyframe(); offerTutorialTip(.motion) },
                open: { beginMotionEditor(target: draft.target); offerTutorialTip(.motion) })
        } else if let cue = selectedAudioCue, cue.locked != true, let range = audioRange(cue) {
            let hasKey = range.keyframe(at: playhead, cue: cue, frameDuration: motionFrameDuration) != nil
            let canOpen = !workspaceKeyframeBlocked
            workspaceKeyframeButtons(hasKey: hasKey,
                canToggle: canOpen && playhead >= range.start && playhead <= range.end,
                canOpen: canOpen, buttonWidth: buttonWidth, toggle: {
                    pausePlayback()
                    updateAudioCue(cue.id) { $0.toggleTimelineKey(at: playhead, range: range, frameDuration: motionFrameDuration) }
                }, open: {
                    activeTool = .audio; inspectorOpen = true
                    toggleAudioTimelineTool(.keyframe)
                })
        }
    }

    func workspaceKeyframeButtons(hasKey: Bool, canToggle: Bool, canOpen: Bool, buttonWidth: CGFloat,
                                  toggle: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                Image(systemName: hasKey ? "diamond.fill" : "diamond")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(hasKey ? AppTheme.accent : AppTheme.primaryText)
                    .frame(width: buttonWidth, height: 44).contentShape(Rectangle())
            }.disabled(!canToggle).opacity(canToggle ? 1 : 0.35)
                .accessibilityLabel(hasKey ? AppString.deleteCurrentKeyframe.localized : AppString.addKeyframeAtCurrentPosition.localized)
                .accessibilityIdentifier("editor.workspaceKeyframe")
                .tutorialHighlight(canToggle && !hasKey && tutorialHighlightsKeyframe, priority: 10)
                .accessibilityAction(named: Text(AppString.detailedKeyframeEditing.localized)) { if canOpen { open() } }
            Button(action: open) {
                VStack(spacing: 1) {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .font(.system(size: EditorPlatformUI.label(16), weight: .semibold))
                    Text(AppString.editKeys.localized).font(.system(size: EditorPlatformUI.label(9), weight: .medium)).lineLimit(2)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.7)
                }.frame(width: buttonWidth, height: 44).contentShape(Rectangle())
            }.disabled(!canOpen).opacity(canOpen ? 1 : 0.35)
                .accessibilityLabel(AppString.detailedKeyframeEditing.localized)
                .accessibilityIdentifier("editor.workspaceKeyframeEdit")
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
