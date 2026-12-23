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
enum SharedTextTool: String, CaseIterable, Identifiable, Hashable {
    case input, style, font, color, background
    case spacing, outline, shadow, placement, advanced, animation
    var titleKey: AppString {
        switch self {
        case .input: return .input
        case .style: return .style
        case .font: return .font
        case .color: return .color
        case .background: return .background_d643b2
        case .spacing: return .spacing
        case .outline: return .outline
        case .shadow: return .shadow
        case .placement: return .textBox
        case .advanced: return .advanced
        case .animation: return .animation
        }
    }
    var displayKey: String { titleKey.rawValue }
    var panelTab: EditorPanelTab {
        switch self {
        case .input: return .input
        case .style: return .style
        case .font: return .font
        case .color: return .color
        case .background: return .background
        case .spacing: return .spacing
        case .outline: return .outline
        case .shadow: return .shadow
        case .placement: return .textBox
        case .advanced: return .advanced
        case .animation: return .animation
        }
    }
    var id: String { rawValue }
    func displayTitle(editingExisting: Bool) -> String {
        self == .input && editingExisting ? AppString.edit_3537f0.rawValue : displayKey
    }
    func displayIcon(editingExisting: Bool) -> String {
        self == .input && editingExisting ? "square.and.pencil" : icon
    }
    var icon: String {
        switch self {
        case .input: return "keyboard"
        case .style: return "textformat.alt"
        case .font: return "textformat"
        case .color: return "paintpalette"
        case .background: return "rectangle.fill"
        case .spacing: return "text.alignleft"
        case .outline: return "textformat.abc"
        case .shadow: return "square.on.square"
        case .placement: return "rectangle.dashed"
        case .advanced: return "wand.and.stars"
        case .animation: return "circle.lefthalf.filled"
        }
    }
}

extension EditorView {
    // 새 텍스트/자막은 내용에 맞게 커지는 상자로 시작합니다. 기존 명시적 크기는 보존합니다.
    func initializeTextBox(_ item: CanvasOverlay) -> CanvasOverlay {
        var result = item
        if result.textDesign == nil {
            result.textDesign = TextDesign()
            result.textDesign?.autoWidth = item.textBoxWidth == nil
        }
        return result
    }

    func measuredTextBox(_ item: CanvasOverlay) -> CanvasOverlay {
        let ratio = CGFloat(CanvasAspectRatio.value(project.canvas) ?? 1)
        let canvas = previewCanvas.width > 0 && previewCanvas.height > 0
            ? previewCanvas : CGSize(width: 1080 * ratio, height: 1080)
        return OverlayArtwork.fixedTextBox(item, in: canvas)
    }

    func beginTextMode(_ existing: CanvasOverlay?, tab: EditorPanelTab = .input) {
        guard project.duration > 0, !overlayDraftMode, existing?.locked != true, existing?.hidden != true else { return }
        textDictation.cancel()
        pausePlayback()
        contextualMoreTrack = nil; contextualOption = nil
        textPreviousSelection = (activeTool, overlaySelection, selectedTrack, pipSelection)
        textModeOriginal = project.canvasOverlays
        textModeHistory = history
        textModeRedo = redoHistory
        let start = min(playhead, max(0, project.duration - 0.1))
        let item = existing ?? initializeTextBox(CanvasOverlay(text: "", x: 0.5, y: 0.5, visibleFrom: start, visibleUntil: min(project.duration, start + 3)))
        if existing == nil {
            var added = item
            added.textTrackID = project.preferredTextTimelineRow(for: added)
            project.overlays = project.canvasOverlays + [added]
        }
        editingOverlay = item.id
        overlaySelection = item.id
        selectedTrack = .overlay(item.id)
        titleDraft = item.text ?? ""
        project.overlays = project.canvasOverlays
        activeTool = .text
        textTab = tab
        textColorTarget = tab == .background ? .backgroundColor : .textColor
        textPaddingDetailed = false
        animationTab = browseMemory.textAnimationTab
        restartOverlayAnimationPreview()
        pipSelection = nil
        textMode = true
        let range = item.interval(duration: project.duration)
        if !item.isVisible(at: playhead, duration: project.duration) || playhead >= project.duration { seek(to: range.lowerBound) }
        textFocused = tab == .input
        offerTutorialTip(.text)
    }

    func updateTextDraft(_ change: (inout CanvasOverlay) -> Void) {
        guard textMode else { return }
        updateOverlayDraft(change)
    }

    func updateOverlayDraft(_ change: (inout CanvasOverlay) -> Void) {
        guard overlayDraftMode, let id = editingOverlay else { return }
        var overlays = project.canvasOverlays
        guard let index = overlays.firstIndex(where: { $0.id == id }) else { return }
        let previous = overlays[index]
        change(&overlays[index])
        overlays[index].refreshAnimationKeyframes(duration: project.duration)
        guard overlays[index] != previous else { return }
        project.overlays = overlays
    }

    func finishTextMode(save: Bool) {
        textDictation.cancel()
        if wantsPlayback { pausePlayback() }
        resetOverlayMove()
        textFocused = false
        let value = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !save || value.isEmpty {
            project.overlays = textModeOriginal
            history = textModeHistory
            redoHistory = textModeRedo
            if let previous = textPreviousSelection {
                activeTool = previous.tool; overlaySelection = previous.overlay
                selectedTrack = previous.track; pipSelection = previous.pip
            } else { overlaySelection = nil; selectedTrack = nil }
        } else {
            updateTextDraft { $0.text = value }
            let final = project.canvasOverlays
            guard commitOverlayWorkspace(original: textModeOriginal, final: final,
                originalUndo: textModeHistory, originalRedo: textModeRedo) else { return }
            if final != textModeOriginal, let item = final.first(where: { $0.id == editingOverlay }) {
                let original = textModeOriginal.first { $0.id == item.id }
                if original?.fontName != item.fontName || original?.fontFile != item.fontFile {
                    let font = TextFontChoice(title: item.fontName ?? AppString.system.rawValue, name: item.fontName, file: item.fontFile)
                    rememberRecent(font.id, scope: .font)
                }
                rememberOverlayAnimations(item, original: original, sticker: false)
            }
        }
        let returnToMore = textTab == .transform
        textMode = false; editingOverlay = nil; textPreviousSelection = nil
        contextualMoreTrack = returnToMore ? selectedTrack : nil
    }

    var textDictationButton: some View {
        Button {
            if textDictation.isBusy { textDictation.stop(); return }
            guard textMode, let id = editingOverlay, !generatingCaptions,
                  recorder == nil, !preparingRecording else { return }
            textFocused = false
            pausePlayback()
            stopAudioAudition()
            let projectID = project.id
            textDictation.start(original: titleDraft, localeIdentifier: textDictationLanguage,
                onUpdate: { value in
                    guard textMode, editingOverlay == id, project.id == projectID else { return }
                    guard titleDraft != value else { return }
                    titleDraft = value
                    updateTextDraft { $0.text = value }
                }, onError: { message in
                    guard textMode, editingOverlay == id, project.id == projectID else { return }
                    // 에러는 입력 패널에 지속 표시합니다(언어 선택 화면에서 재조회 가능).
                    textFocused = false
                }, restoreAudio: {
                    if scenePhase == .active && editorViewVisible {
                        do { try configurePlaybackAudio() }
                        catch { showEditorSnackbar(AppString.couldNotPreparePlaybackAudioValue.format( error.localizedDescription), icon: "speaker.slash") }
                    } else {
                        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                    }
                })
        } label: {
            Image(systemName: textDictation.isBusy ? "stop.fill" : "mic.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(textDictation.isBusy ? Color.red : AppTheme.accent)
                .frame(width: 44, height: 44)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
        }
        .disabled(textDictation.phase == .finishing || generatingCaptions || recorder != nil || preparingRecording)
        .accessibilityLabel(FrameLocalization.text(textDictation.isBusy ? AppString.stopVoiceInput.rawValue : AppString.enterTextByVoice.rawValue))
        .accessibilityIdentifier("editor.textDictation.microphone")
    }

    private var textDictationInputField: some View {
        Group {
            if textDictation.isBusy {
                // 키보드 편집은 잠그되, 실시간 음성 결과는 일반 Text로 직접 렌더링합니다.
                Text(verbatim: titleDraft.isEmpty ? AppString.enterTextHere.localized : titleDraft)
                    .foregroundStyle(titleDraft.isEmpty ? AppTheme.secondaryText : Color.primary)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(AppString.enterTextHere.localized, text: Binding(
                    get: { titleDraft },
                    set: { value in
                        guard !textDictation.isBusy else { return }
                        titleDraft = value
                        updateTextDraft { $0.text = value }
                    }), axis: .vertical)
                    .lineLimit(1...3)
                    .focused($textFocused)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityIdentifier("editor.textDictation.input")
        .tutorialHighlight(!textDictation.isBusy && (tutorialStep == .text || tutorialTip == .text), priority: 10)
    }

    private var textDictationLanguageControls: some View {
        HStack(spacing: 8) {
            Text(verbatim: textDictation.phase == .listening ? AppString.listening.localized :
                 textDictation.phase == .preparing ? FrameLocalization.text(textDictation.preparationStatus) :
                 textDictation.phase == .finishing ? AppString.finalizingSpeechRecognition.localized : AppString.speakToEnterText.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                .accessibilityIdentifier("editor.textDictation.status")
            Spacer()
            Button {
                textFocused = false
                showTextDictationLanguagePicker = true
            } label: {
                Label(textDictationLanguage.isEmpty ? AppString.systemLanguage.localized :
                      FrameLocalization.currentLocale.localizedString(forIdentifier: textDictationLanguage) ?? textDictationLanguage,
                      systemImage: "globe")
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(AppTheme.accent).frame(minHeight: 44)
            }
            .disabled(textDictation.isBusy)
            .accessibilityIdentifier("editor.textDictation.language")
            if textUsesSoftwareKeyboardLayout {
                Button { textFocused = false } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 44)
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                    .accessibilityLabel(AppString.hideKeyboard.localized)
            }
        }
        .padding(.horizontal, 10)
        .sheet(isPresented: $showTextDictationLanguagePicker) {
            TextDictationLanguagePicker(selection: $textDictationLanguage) {
                textDictation.clearError()
            }
        }
    }

    func textModePanel(scrollOptions: Bool = false) -> some View {
        let editingExisting = textModeOriginal.contains { $0.id == editingOverlay }
        return VStack(spacing: 0) {
            EditorWorkspaceHeader(title: textTab == .input ? (editingExisting ? AppString.editText_4268f6.rawValue : AppString.textInput.rawValue) : textTab.displayKey, subtitle: AppString.textAndCaptions.rawValue) {
                EditorHeaderActionButton(.cancel, label: AppString.cancelTextEditing.rawValue) { finishTextMode(save: false) }
            } trailing: {
                EditorHeaderActionButton(.confirm, label: AppString.finishTextEditing.rawValue) { finishTextMode(save: true) }
            }
            Divider()
            // 입력 중에는 키보드 공간을 확보하고 나머지 도구는 닫을 때 복원합니다.
            if !textUsesSoftwareKeyboardLayout && textTab != .transform {
            ScrollViewReader { tabs in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: EditorInlinePanelMetrics.buttonSpacing) {
                    ForEach(SharedTextTool.allCases) { tool in
                        EditorControlTab(title: tool.displayTitle(editingExisting: editingExisting), icon: tool.displayIcon(editingExisting: editingExisting), selected: textTab == tool.panelTab) {
                            textTab = tool.panelTab
                            textColorTarget = tool == .background ? .backgroundColor : .textColor
                            textFocused = tool == .input
                            if tool == .animation {
                                restartOverlayAnimationPreview()
                                if let range = detailPlaybackRange, !range.contains(playhead) { seek(to: range.lowerBound) }
                            }
                        }.frame(minWidth: EditorPlatformUI.control(74, 94)).id(tool.panelTab.rawValue)
                    }
                }.scrollTargetLayout().padding(.horizontal, 10).padding(.vertical, 4)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.tabs"),
                                   validIDs: SharedTextTool.allCases.map { $0.panelTab.rawValue }, anchor: .leading)
              .onAppear { DispatchQueue.main.async { tabs.scrollTo(textTab.rawValue) } }
              .onChange(of: textTab) { _, tab in tabs.scrollTo(tab.rawValue) }
            }
            Divider()
            }
            if textTab == .input {
                ScrollView {
                HStack(alignment: .top, spacing: 8) {
                    textDictationInputField
                    textDictationButton
                }.padding(.horizontal, 10).padding(.top, 6)
                textDictationLanguageControls
                if let message = textDictation.lastError {
                    Text(FrameLocalization.text(message))
                        .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .accessibilityIdentifier("editor.textDictation.error")
                }
                }.tutorialTargetViewport().scrollIndicators(.visible)
            } else if let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                if textTab == .transform {
                    EditorResetRow { updateOverlayDraft { $0.resetOverlayTransform(includePosition: true) } }
                } else { textDesignResetRow }
                if scrollOptions {
                    ScrollView(.vertical, showsIndicators: true) { textFormatOptions(item) }
                        .id(textTab == .animation ? textTab.rawValue + ":" + animationTab.rawValue : textTab.rawValue)
                } else {
                    textFormatOptions(item)
                }
            }
        }.buttonStyle(.plain)
            .foregroundStyle(AppTheme.primaryText)
            .background(AppTheme.surface)
        .sheet(isPresented: $showTextFontBrowser) {
            if textMode, let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                TextFontBrowser(choices: [.system] + importedTextFonts + ProjectFont.systemChoices, current: item,
                                onSelect: selectTextFont, search: $browseMemory.font.query, browseMemory: $browseMemory)
            }
        }
        .alert(AppString.customColor.localized, isPresented: $showTextHexEditor) {
            TextField("RRGGBB", text: $textHexDraft)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(AppString.cancel.localized, role: .cancel) {}
            Button(AppString.apply.localized) {
                if let hex = OverlayArtwork.normalizedHex(textHexDraft) {
                    applyTextColor(hex, background: textColorTarget == .backgroundColor)
                }
            }.disabled(OverlayArtwork.normalizedHex(textHexDraft) == nil)
        } message: {
            Text(AppString.enterA6DigitHexColorCodeEGFf6347.localized)
        }
        .alert(AppString.saveStylePreset.localized, isPresented: $showTextPresetName) {
            TextField(AppString.presetName.localized, text: $textPresetName)
            Button(AppString.cancel.localized, role: .cancel) {}
            Button(AppString.save.localized) { saveCurrentTextPreset() }
                .disabled(textPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text(AppString.textContentAndTimingAreNotSavedImportedFontsAreReusedOnlyInT_634ac4.localized)
        }
        .sheet(isPresented: $showTextBatchSheet) {
            if let source = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                TextStyleBatchSheet(items: TextStyleBatchPolicy.captions(in: project.canvasOverlays, excluding: source.id),
                    selection: $textBatchSelection, apply: {
                        guard let latest = project.canvasOverlays.first(where: { $0.id == editingOverlay }) else { return }
                        project.overlays = TextStyleBatchPolicy.applying(source: latest, selected: textBatchSelection,
                                                                        to: project.canvasOverlays)
                        showTextBatchSheet = false
                    }, cancel: { showTextBatchSheet = false })
            }
        }
    }

    func textOption<Content: View>(_ label: String, selected: Bool,
                                           action: @escaping () -> Void,
                                           @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                content()
                Text(FrameLocalization.text(label)).font(.system(size: EditorPlatformUI.label(11), weight: selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10).frame(minWidth: EditorPlatformUI.sample(58), minHeight: EditorPlatformUI.sample(58))
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
            .background(selected ? AppTheme.accent.opacity(0.12) : AppTheme.elevated,
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityLabel(Text(FrameLocalization.text(label)))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func textFormatOptions(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            if textTab == .transform {
                textPositionPresets(item).padding(.horizontal, 12)
                overlayTransformControls(item, includePosition: true).padding(.horizontal, 12).id("transform")
            } else if textTab == .style {
                textStylePanel(item).id("style")
            } else if textTab == .color {
                textColorOptions(item).id("colors")
                textForegroundDesignPanel(item).id("foreground.design")
            } else if textTab == .font {
                textFontOptions(item).id("fonts")
                textFontDesignPanel(item).id("font.design")
            } else if textTab == .background {
                textColorOptions(item).id("background.colors")
                textBackgroundDesignPanel(item).id("background.design")
            } else if textTab == .spacing || textTab == .alignment {
                textSpacingDesignPanel(item).id("spacing.design")
            } else if textTab == .outline {
                textOutlineDesignPanel(item).id("outline.design")
            } else if textTab == .shadow {
                textShadowDesignPanel(item).id("shadow.design")
            } else if textTab == .textBox {
                textBoxDesignPanel(item).id("box.design")
            } else if textTab == .advanced {
                textCurveDesignPanel(item).id("curve.design")
            } else if textTab == .animation {
                overlayAnimationPanel(item, sticker: false)
            }
        }.scrollTargetLayout().padding(.bottom, 8)
    }

    func textSegment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        EditorControlTab(title: title, selected: selected, action: action)
    }

    @ViewBuilder
    func textStyleOptions(_ item: CanvasOverlay) -> some View {
        ForEach(BuiltInTextStyle.all) { preset in
            textOption(preset.title, selected: (item.style ?? "default") == preset.id, action: {
                updateTextDraft { preset.apply(to: &$0) }
            }) {
                Image(uiImage: OverlayArtwork.previewImage(for: preset.sample, size: CGSize(width: 100, height: 52), fontSize: 32))
                    .resizable().scaledToFit().frame(width: EditorPlatformUI.sample(50), height: EditorPlatformUI.sample(26))
            }.id(preset.id)
        }
    }

    func textStylePanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) { textStyleOptions(item) }.scrollTargetLayout()
                    .padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.styles"), anchor: .leading)
            HStack(spacing: 6) {
                textFormatToggle(AppString.underline.rawValue, icon: "underline", selected: item.isUnderlined == true) {
                    updateTextDraft { $0.isUnderlined = !($0.isUnderlined ?? false) }
                }
                textFormatToggle(AppString.italic.rawValue, icon: "italic", selected: item.isItalic == true) {
                    updateTextDraft { $0.isItalic = !($0.isItalic ?? false) }
                }
                textFormatToggle(AppString.strikethrough.rawValue, icon: "strikethrough", selected: item.textDesign?.strike == true) {
                    updateTextDesign { $0.strike.toggle() }
                }
            }.padding(.horizontal, 12)
            textUserPresetPanel(item)
        }
    }

    func textFormatToggle(_ label: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                Text(FrameLocalization.text(label)).font(.system(size: 10, weight: .medium)).lineLimit(1)
            }.frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }



    func applyTextColor(_ hex: String, background: Bool) {
        guard let value = OverlayArtwork.normalizedHex(hex) else { return }
        updateTextDraft { item in
            if background {
                item.textBackground = value
                if item.textBackgroundOpacity == nil || item.textBackgroundOpacity == 0 { item.textBackgroundOpacity = 1 }
            } else {
                item.textColor = value
            }
        }
    }

    func textColorOptions(_ item: CanvasOverlay) -> some View {
        let background = textColorTarget == .backgroundColor
        let current = background ? OverlayArtwork.textBackgroundBaseColor(for: item) : OverlayArtwork.textForegroundColor(for: item)
        let selectedHex = OverlayArtwork.hexString(for: current) ?? "FFFFFF"
        let transparent = background && current.cgColor.alpha == 0
        let isDefault = background ? item.textBackground == nil && item.textBackgroundOpacity == nil : item.textColor == nil
        return VStack(spacing: 8) {
            textColorControls(background: background, current: current, transparent: transparent, selectedHex: selectedHex, isDefault: isDefault)
            textColorSwatches(background: background, transparent: transparent, selectedHex: selectedHex)

            if background && !transparent {
                HStack(spacing: 10) {
                    Text(AppString.backgroundOpacity.localized).font(.system(size: 12, weight: .medium))
                    Slider(value: Binding(
                        get: { Double(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha) },
                        set: { value in updateTextDraft { $0.textBackgroundOpacity = value } }),
                           in: 0...1, step: 0.01).tint(AppTheme.accent)
                    Text("\(Int((Double(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha) * 100).rounded()))%")
                        .font(.system(size: 11, design: .monospaced)).frame(width: 43, alignment: .trailing)
                }.padding(.horizontal, 12)
            }
        }
    }

    func textColorControls(background: Bool, current: UIColor,
                           transparent: Bool, selectedHex: String, isDefault: Bool) -> some View {
        SharedTextColorControls(current: current, transparent: transparent, selectedHex: selectedHex,
            resetLabel: AppString.defaultText.rawValue, isReset: isDefault, onColor: { applyTextColor($0, background: background) },
            onHex: {
                textHexDraft = selectedHex
                showTextHexEditor = true
            }, onReset: {
                updateTextDraft {
                    if background { $0.textBackground = nil; $0.textBackgroundOpacity = nil }
                    else { $0.textColor = nil }
                }
            })
    }

    func textColorSwatches(background: Bool, transparent: Bool, selectedHex: String) -> some View {
        SharedTextColorSwatches(selectedHex: transparent ? nil : selectedHex, label: textColorTarget.displayKey,
            allowsTransparent: background, transparent: transparent,
            onColor: { applyTextColor($0, background: background) },
            onTransparent: { updateTextDraft { $0.textBackground = "transparent"; $0.textBackgroundOpacity = nil } })
            .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.colors", category: textColorTarget.rawValue), anchor: .leading)
            .frame(height: 83)
    }

    func beginFontImport(for item: CanvasOverlay) {
        guard item.text != nil, item.locked != true, fontImportRequest == nil else { return }
        pausePlayback()
        textFocused = false
        pendingFontImportError = nil
        fontImportError = nil
        fontImportRequest = FontImportRequest(projectID: project.id, overlayID: item.id)
    }

    func importTextFont(_ source: URL, request: FontImportRequest) {
        guard request.projectID == project.id,
              let index = project.canvasOverlays.firstIndex(where: { $0.id == request.overlayID }),
              project.canvasOverlays[index].text != nil,
              project.canvasOverlays[index].locked != true,
              !textMode || editingOverlay == request.overlayID else {
            pendingFontImportError = FontImportError.targetChanged.localizedDescription
            return
        }
        do {
            let directory = library.projectFile("fonts", projectID: request.projectID).deletingLastPathComponent()
            let choice = try ProjectFont.importFile(source, into: directory)

            // 새로 가져온 글꼴이 가로 목록의 맨 앞에 표시되도록 합니다.
            importedTextFonts.removeAll { $0.id == choice.id }
            importedTextFonts.insert(choice, at: 0)
            if textMode && editingOverlay == request.overlayID {
                // 서식 선택은 완료 버튼으로 확정하고 취소 시 기존 서식으로 복원합니다.
                selectTextFont(choice)
            } else {
                var overlays = project.canvasOverlays
                guard let target = overlays.firstIndex(where: { $0.id == request.overlayID }) else {
                    throw FontImportError.targetChanged
                }
                pushUndo()
                overlays[target].fontName = choice.name
                overlays[target].fontFile = choice.file
                project.overlays = overlays
                persist()
                rememberRecent(choice.id, scope: .font)
            }
        } catch {
            pendingFontImportError = error.localizedDescription
        }
    }

    func selectTextFont(_ choice: TextFontChoice) {
        updateTextDraft { $0.fontName = choice.name; $0.fontFile = choice.file }
    }

    func rememberOverlayAnimations(_ item: CanvasOverlay, original: CanvasOverlay?, sticker: Bool) {
        for (value, previous, scope) in [
            (item.animationIn, original?.animationIn, sticker ? EditorRecentUsage.Scope.stickerIn : .textIn),
            (item.animationOut, original?.animationOut, sticker ? EditorRecentUsage.Scope.stickerOut : .textOut),
            (item.animationLoop, original?.animationLoop, sticker ? EditorRecentUsage.Scope.stickerLoop : .textLoop)
        ] {
            if let value, value != "none", value != previous { rememberRecent(value, scope: scope) }
        }
    }

    func quickTextFonts(_ item: CanvasOverlay) -> [TextFontChoice] {
        var choices = [TextFontChoice.system] + importedTextFonts + Array(ProjectFont.recommendedChoices.dropFirst())
        if !choices.contains(where: { $0.matches(item) }), let name = item.fontName {
            choices.insert(TextFontChoice(title: name, name: name, file: item.fontFile), at: 1)
        }
        let all = [TextFontChoice.system] + importedTextFonts + ProjectFont.systemChoices
        let recent = EditorRecentUsage.ordered(all, ids: recentIDs(.font), id: \.id)
        let ids = Set(recent.map(\.id))
        return recent + choices.filter { !ids.contains($0.id) }
    }

    func textFontOptions(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Button { showTextFontBrowser = true } label: {
                    Label(AppString.allFonts.localized, systemImage: "list.bullet").font(.system(size: 12, weight: .semibold))
                        .frame(minHeight: 40)
                }.foregroundStyle(AppTheme.primaryText)
                Spacer()
                Button { beginFontImport(for: item) } label: {
                    Label(AppString.importFont.localized, systemImage: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10)
                        .frame(minHeight: 40).foregroundStyle(AppTheme.accent)
                        .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                }.accessibilityHint(AppString.selectATtfOrOtfFile.localized)
            }.padding(.horizontal, 12).padding(.top, 4)
            if let name = item.fontName, item.fontFile != nil {
                let title = importedTextFonts.first(where: { $0.matches(item) })?.title ?? name
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                    Text(AppString.importedFontValue.format( title)).lineLimit(1)
                    Spacer(minLength: 0)
                }.font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
                if ProjectFont.hasMissingLetterGlyphs(in: item.text ?? "", fontName: name) {
                    Label(AppString.charactersMissingFromThisFontEGKoreanMayUseTheSystemFont.localized, systemImage: "info.circle")
                        .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(quickTextFonts(item)) { choice in
                        textOption(choice.title, selected: choice.matches(item), action: { selectTextFont(choice) }) {
                            Text(AppString.aa.localized).font(choice.name.map { Font.custom($0, size: 21) } ?? Font.system(size: 21, weight: .bold))
                                .lineLimit(1)
                        }.frame(maxWidth: 140).id(choice.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.fonts"), validIDs: quickTextFonts(item).map(\.id), anchor: .leading)
        }
    }

    @ViewBuilder
    func textAlignmentOptions(_ item: CanvasOverlay) -> some View {
        ForEach([(AppString.left.rawValue, "left", "text.alignleft"), (AppString.center_d41ad4.rawValue, "center", "text.aligncenter"),
                 (AppString.right.rawValue, "right", "text.alignright")], id: \.1) { label, value, icon in
            textOption(label, selected: (item.textAlignment ?? "center") == value, action: {
                updateTextDraft { $0.textAlignment = value }
            }) { Image(systemName: icon).font(.system(size: 20)) }.id(value)
        }
    }

    @ViewBuilder
    func textAnimationOptions(_ item: CanvasOverlay) -> some View {
        let transitionChoices: [(String, String, String)] = [
            (AppString.none.rawValue, "none", "nosign"), (AppString.fade.rawValue, "fade", "circle.lefthalf.filled"),
            (AppString.zoomIn_11c2e8.rawValue, "zoom", "arrow.up.left.and.arrow.down.right"), (AppString.zoomOut_69d1c5.rawValue, "shrink", "arrow.down.right.and.arrow.up.left"),
            (AppString.zoomFade.rawValue, "zoomFade", "sparkles"), (AppString.pop.rawValue, "pop", "burst"),
            (AppString.left.rawValue, "left", "arrow.left"), (AppString.right.rawValue, "right", "arrow.right"),
            (AppString.top_e0bebb.rawValue, "up", "arrow.up"), (AppString.bottom_8f2ea9.rawValue, "down", "arrow.down"),
            (AppString.topLeft_3de5c1.rawValue, "diagonalUp", "arrow.up.left"), (AppString.bottomRight_78322e.rawValue, "diagonalDown", "arrow.down.right"),
            (AppString.rotate.rawValue, "spin", "arrow.clockwise"), (AppString.skew.rawValue, "tilt", "rotate.right"),
            (AppString.bounce_6f412b.rawValue, "bounceIn", "arrow.up.and.down")
        ]
        let loopChoices: [(String, String, String)] = [
            (AppString.none.rawValue, "none", "nosign"), (AppString.heartbeat_9af0e2.rawValue, "pulse", "heart"), (AppString.float_8caa96.rawValue, "float", "waveform.path"),
            (AppString.blink.rawValue, "blink", "sparkles"), (AppString.shake_46acc9.rawValue, "shake", "arrow.left.and.right"),
            (AppString.swing.rawValue, "swing", "rotate.left"), (AppString.bounce_6f412b.rawValue, "bounce", "arrow.up.and.down"),
            (AppString.breathing.rawValue, "breathe", "circle.dotted"), (AppString.horizontalMovement.rawValue, "drift", "arrow.left.and.right.circle"),
            (AppString.rotate.rawValue, "rotate", "arrow.clockwise"), (AppString.heartbeat_3f27ce.rawValue, "heartbeat", "waveform.path.ecg"),
            (AppString.tremble.rawValue, "wiggle", "waveform")
        ]
        let current = animationTab == .entrance ? item.animationIn : animationTab == .exit ? item.animationOut : item.animationLoop
        let choices = animationTab == .loop ? loopChoices : transitionChoices
        let scope: EditorRecentUsage.Scope = stickerMode
            ? (animationTab == .entrance ? .stickerIn : animationTab == .exit ? .stickerOut : .stickerLoop)
            : (animationTab == .entrance ? .textIn : animationTab == .exit ? .textOut : .textLoop)
        let recent = EditorRecentUsage.ordered(choices, ids: recentIDs(scope), id: { $0.1 })
        let ordered = EditorRecentUsage.prioritized(choices, ids: recentIDs(scope), id: { $0.1 })
        if !recent.isEmpty {
            Text(AppString.recentlyUsed.localized).font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.secondaryText)
        }
        ForEach(ordered, id: \.1) { label, value, icon in
            if !recent.isEmpty, value == ordered.dropFirst(recent.count).first?.1 {
                Divider().frame(height: 38)
                Text(AppString.all.localized).font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.secondaryText)
            }
            EditorAnimationChoiceTile(title: label, icon: icon, selected: (current ?? "none") == value) {
                let selected = value == "none" ? nil : value
                updateOverlayDraft { overlay in
                    overlay.animationReference = nil
                    if animationTab == .entrance { overlay.animationIn = selected }
                    else if animationTab == .exit { overlay.animationOut = selected }
                    else { overlay.animationLoop = selected }
                }
                restartOverlayAnimationPreview()
            }.id(value)
        }
    }

    func textAnimationTiming(_ item: CanvasOverlay) -> some View {
        let loop = animationTab == .loop
        let entering = animationTab == .entrance
        let current = loop ? item.animationLoop : entering ? item.animationIn : item.animationOut
        let interval = item.interval(duration: project.duration)
        let limit = min(2, max(0.001, interval.upperBound - interval.lowerBound) / 2)
        let minimum = min(0.1, limit)
        let value = loop ? OverlayAnimationState.loopSpeed(for: item) : OverlayAnimationState.span(for: item, duration: project.duration, entering: entering, useReference: false)
        return textDesignSlider(loop ? AppString.loopSpeed.rawValue : AppString.effectDuration.rawValue, value: value,
            range: loop ? 0.5...2.0 : minimum...max(minimum + 0.00001, limit),
            step: loop ? 0.01 : min(0.01, max(0.00001, limit - minimum)),
            format: loop ? "%.2f×" : AppString.valueS_ea3f2f.rawValue, resetValue: loop ? 1 : min(0.5, limit)) { next in
                updateOverlayDraft {
                    $0.animationReference = nil
                    if loop { $0.animationLoopSpeed = next }
                    else if entering { $0.animationInDuration = next }
                    else { $0.animationOutDuration = next }
                }
                restartOverlayAnimationPreview()
            }.padding(.horizontal, 12)
            .disabled(current == nil || current == "none" || (!loop && limit <= minimum))
            .opacity(current == nil || current == "none" ? 0.45 : 1)
    }

    // Detailed controls share the active draft, its existing cancel/confirm transaction
    // and a resolution-independent design model. No composition rebuild per slider tick.
    func updateTextDesign(_ change: (inout TextDesign) -> Void) {
        updateTextDraft { item in
            var design = item.effectiveTextDesign
            change(&design)
            item.textDesign = design
        }
    }

    func textDesignSlider(_ label: String, value: Double, range: ClosedRange<Double>,
                          step: Double = 0.01, multiplier: Double = 1, format: String = "%.0f%%",
                          resetValue: Double,
                          change: @escaping (Double) -> Void) -> some View {
        EditorLayerValueSlider(title: label, value: TextDesign.bound(value, range), range: range, step: step,
            format: format, multiplier: multiplier, resetValue: resetValue, change: change)
    }

    func designValue(_ label: String, _ design: TextDesign, _ key: WritableKeyPath<TextDesign, Double>,
                     _ range: ClosedRange<Double>, step: Double = 0.01, multiplier: Double = 100,
                     format: String = "%.0f%%") -> some View {
        textDesignSlider(label, value: design[keyPath: key], range: range, step: step, multiplier: multiplier,
                         format: format, resetValue: TextDesign()[keyPath: key]) { value in updateTextDesign { $0[keyPath: key] = value } }
    }

    func designChoice(_ title: String, _ choices: [(String, String)], value: String,
                      change: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(FrameLocalization.text(title)).font(.system(size: 12, weight: .semibold))
            HStack(spacing: EditorInlinePanelMetrics.buttonSpacing) {
                ForEach(choices, id: \.1) { label, key in
                    textSegment(label, selected: value == key) { change(key) }
                }
            }
        }
    }

    @ViewBuilder
    var textDesignResetRow: some View {
        switch textTab {
        case .font:
            designReset { updateTextDesign { $0.fontScale = 1; $0.weight = "original" } }
        case .color:
            designReset { updateTextDesign { $0.fillOpacity = 1; $0.textGradient = false; $0.textGradientEnd = "FFB36B"; $0.textGradientAngle = 0 } }
        case .background:
            designReset {
                updateTextDesign {
                    let defaults = TextDesign()
                    $0.paddingTop = defaults.paddingTop; $0.paddingBottom = defaults.paddingBottom
                    $0.paddingLeft = defaults.paddingLeft; $0.paddingRight = defaults.paddingRight
                    $0.corner = defaults.corner; $0.backgroundRegion = defaults.backgroundRegion
                    $0.borderColor = defaults.borderColor; $0.borderWidth = 0; $0.borderOpacity = 1
                    $0.backgroundGradient = false; $0.backgroundGradientEnd = defaults.backgroundGradientEnd
                    $0.backgroundGradientAngle = 0
                }
            }
        case .spacing, .alignment:
            designReset { updateTextDraft { $0.letterSpacing = nil; $0.lineSpacing = nil; $0.textAlignment = nil; $0.textDesign?.verticalAlignment = "center" } }
        case .outline:
            designReset {
                updateTextDraft { $0.outline = nil; $0.textDesign?.outlineColor = "000000"; $0.textDesign?.outlineWidth = 3
                    $0.textDesign?.outlineOpacity = 1; $0.textDesign?.secondOutline = false
                    $0.textDesign?.secondOutlineColor = "FFFFFF"; $0.textDesign?.secondOutlineWidth = 4 }
            }
        case .shadow:
            designReset {
                updateTextDraft { $0.textShadow = nil; $0.textDesign?.shadowColor = "000000"; $0.textDesign?.shadowOpacity = 0.8
                    $0.textDesign?.shadowDistance = 0.1; $0.textDesign?.shadowDirection = 53; $0.textDesign?.shadowBlur = 0.12 }
            }
        case .textBox:
            designReset {
                updateTextDraft { target in
                    target.textBoxWidth = nil; target.textBoxHeight = nil
                    target.textDesign?.autoWidth = true; target.textDesign?.wrapping = "word"
                    if target.textDesign == nil { target.textDesign = target.effectiveTextDesign }
                }
            }
        case .advanced:
            designReset { updateTextDesign { $0.curvature = 0; $0.curveMode = nil; $0.circleRadius = nil; $0.glyphTilt = nil } }
        case .style:
            designReset {
                updateTextDraft {
                    $0.textDesign = nil; $0.textColor = nil; $0.textBackground = nil; $0.textBackgroundOpacity = nil
                    $0.fontName = nil; $0.fontFile = nil; $0.textAlignment = nil; $0.letterSpacing = nil; $0.lineSpacing = nil
                    $0.textBoxWidth = nil; $0.textBoxHeight = nil; $0.style = nil; $0.outline = nil; $0.textShadow = nil
                    $0.isItalic = nil; $0.isUnderlined = nil
                }
            }
        default: EmptyView()
        }
    }

    func designReset(_ action: @escaping () -> Void) -> some View {
        EditorResetRow(action: action)
    }

    func designColor(_ title: String, _ design: TextDesign, _ key: WritableKeyPath<TextDesign, String>,
                     fallback: String) -> some View {
        TextDesignColorField(title: title, hex: design[keyPath: key], fallback: fallback) { value in
            updateTextDesign { $0[keyPath: key] = value }
        }
    }

    func textFontDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            designValue(AppString.fontSize.rawValue, d, \.fontScale, 0.25...3)
            designChoice(AppString.fontWeight.rawValue, [(AppString.basic.rawValue, "original"), (AppString.normal_666599.rawValue, "regular"), (AppString.medium.rawValue, "medium"), (AppString.bold.rawValue, "bold"), (AppString.heavy.rawValue, "heavy")], value: d.weight) {
                value in updateTextDesign { $0.weight = value }
            }
            Text(AppString.importedFontWeightCanOnlyBeChangedIfTheFontSupportsIt.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textForegroundDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            designValue(AppString.textOpacity.rawValue, d, \.fillOpacity, 0...1)
            Toggle(AppString.textGradient.localized, isOn: Binding(get: { d.textGradient }, set: { value in updateTextDesign { $0.textGradient = value } }))
                .tint(AppTheme.accent)
            if d.textGradient {
                designColor(AppString.gradientEndColor.rawValue, d, \.textGradientEnd, fallback: "FFB36B")
                designValue(AppString.gradientAngle.rawValue, d, \.textGradientAngle, -180...180, step: 1, multiplier: 1, format: "%.0f°")
            }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textBackgroundDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            designChoice(AppString.backgroundArea.rawValue, [(AppString.box.rawValue, "box"), (AppString.content.rawValue, "tight"), (AppString.byLine.rawValue, "lines")], value: d.backgroundRegion) {
                value in updateTextDesign { $0.backgroundRegion = value }
            }
            Text(AppString.fixedBoxesChangeTheirInnerPaddingContentOrLineBasedBackgroun_9d2b99.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            designChoice(AppString.paddingReferenceSize.rawValue, [(AppString.basic.rawValue, "basic"), (AppString.details.rawValue, "detail")],
                         value: textPaddingDetailed ? "detail" : "basic") { textPaddingDetailed = $0 == "detail" }
            if textPaddingDetailed {
                designValue(AppString.topPadding.rawValue, d, \.paddingTop, 0...3)
                designValue(AppString.bottomPadding.rawValue, d, \.paddingBottom, 0...3)
                designValue(AppString.leftPadding.rawValue, d, \.paddingLeft, 0...3)
                designValue(AppString.rightPadding.rawValue, d, \.paddingRight, 0...3)
            } else {
                textDesignSlider(AppString.horizontalPadding.rawValue, value: (d.paddingLeft + d.paddingRight)/2, range: 0...3, multiplier: 100, resetValue: TextDesign().paddingLeft) {
                    value in updateTextDesign { $0.paddingLeft = value; $0.paddingRight = value }
                }
                textDesignSlider(AppString.verticalPadding.rawValue, value: (d.paddingTop + d.paddingBottom)/2, range: 0...3, multiplier: 100, resetValue: TextDesign().paddingTop) {
                    value in updateTextDesign { $0.paddingTop = value; $0.paddingBottom = value }
                }
            }
            designValue(AppString.cornerRadius.rawValue, d, \.corner, 0...3)
            textBackgroundBorderPanel(d)
            textBackgroundGradientPanel(d)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textBackgroundBorderPanel(_ d: TextDesign) -> some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Divider()
            Text(AppString.backgroundBorder.localized).font(.system(size: 12, weight: .semibold))
            designValue(AppString.thicknessRelativeToTextSize.rawValue, d, \.borderWidth, 0...0.5, step: 0.005, multiplier: 100, format: "%.1f%%")
            Text(AppString.theBorderIsDrawnInsideTheBackgroundFontAndBackgroundSizesAre_21b148.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            if d.borderWidth > 0 {
                designColor(AppString.borderColor.rawValue, d, \.borderColor, fallback: "FFFFFF")
                designValue(AppString.borderOpacity.rawValue, d, \.borderOpacity, 0...1)
            }
        }
    }

    func textBackgroundGradientPanel(_ d: TextDesign) -> some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Divider()
            Toggle(AppString.backgroundGradient.localized, isOn: Binding(get: { d.backgroundGradient }, set: { value in
                updateTextDraft { item in
                    var design = item.textDesign ?? TextDesign()
                    design.backgroundGradient = value
                    item.textDesign = design
                    if value && OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha == 0 {
                        item.textBackground = "000000"; item.textBackgroundOpacity = 1
                    }
                }
            })).tint(AppTheme.accent)
            if d.backgroundGradient {
                designColor(AppString.gradientEndColor.rawValue, d, \.backgroundGradientEnd, fallback: "7C4DFF")
                designValue(AppString.gradientAngle.rawValue, d, \.backgroundGradientAngle, -180...180, step: 1, multiplier: 1, format: "%.0f°")
            }
        }
    }

    func textSpacingDesignPanel(_ item: CanvasOverlay) -> some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            textDesignSlider(AppString.letterSpacing.rawValue, value: item.letterSpacing ?? 0, range: -10...30, step: 0.1,
                             format: "%.1f", resetValue: 0) { value in updateTextDraft { $0.letterSpacing = value; if $0.textDesign == nil { $0.textDesign = $0.effectiveTextDesign } } }
            textDesignSlider(AppString.lineSpacing.rawValue, value: item.lineSpacing ?? 0, range: 0...30, step: 0.1,
                             format: "%.1f", resetValue: 0) { value in updateTextDraft { $0.lineSpacing = value; if $0.textDesign == nil { $0.textDesign = $0.effectiveTextDesign } } }
            designChoice(AppString.horizontalAlignment.rawValue, [(AppString.left.rawValue, "left"), (AppString.center_d41ad4.rawValue, "center"), (AppString.right.rawValue, "right")],
                         value: item.textAlignment ?? "center") { value in updateTextDraft { $0.textAlignment = value } }
            designChoice(AppString.verticalAlignment.rawValue, [(AppString.top_e0bebb.rawValue, "top"), (AppString.center_d41ad4.rawValue, "center"), (AppString.bottom_8f2ea9.rawValue, "bottom")],
                         value: item.textDesign?.verticalAlignment ?? "center") { value in updateTextDesign { $0.verticalAlignment = value } }
            Text(AppString.verticalAlignmentAdjustsExtraSpaceWhenAMinimumHeightIsSet.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    // Canvas placement is separate from paragraph alignment and preserves existing motion.
    func textPositionPresets(_ item: CanvasOverlay) -> some View {
        let ratio = CGFloat(CanvasAspectRatio.value(project.canvas) ?? 1)
        let canvas = previewCanvas.width > 0 && previewCanvas.height > 0
            ? previewCanvas : CGSize(width: 1080 * ratio, height: 1080)
        let size = OverlayArtwork.layout(for: item, in: canvas).size
        let pose = item.motionValue(at: playhead)
        let radians = pose.rotation * .pi / 180
        let w = Double(size.width) * pose.scale
        let h = Double(size.height) * pose.scale
        let insetX = min(0.5, max(0.04, (abs(cos(radians))*w + abs(sin(radians))*h) / (2*Double(canvas.width)) + 0.04))
        let insetY = min(0.5, max(0.04, (abs(sin(radians))*w + abs(cos(radians))*h) / (2*Double(canvas.height)) + 0.04))
        let xs = [insetX, 0.5, 1-insetX], ys = [insetY, 0.5, 1-insetY]
        let labels: [[AppString]] = [
            [.topLeftCorner, .top_e0bebb, .topRightCorner],
            [.left, .center_d41ad4, .right],
            [.bottomLeftCorner, .bottom_8f2ea9, .bottomRightCorner]
        ]
        return VStack(alignment: .leading, spacing: 6) {
            Text(AppString.position.localized).font(.system(size: 12, weight: .semibold))
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { column in
                        let point = CGPoint(x: xs[column], y: ys[row])
                        let selected = abs(pose.position.x - point.x) < 0.015 && abs(pose.position.y - point.y) < 0.015
                        Button {
                            updateTextDraft { $0.setStaticPosition(point, at: playhead) }
                        } label: {
                            Text(labels[row][column].localized)
                                .font(.system(size: 12, weight: .medium)).lineLimit(2)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(selected ? AppTheme.accentForeground : AppTheme.primaryText)
                                .background(selected ? AppTheme.accent : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("editor.text.position.\(row).\(column)")
                    }
                }
            }
        }
    }

    func textBoxDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.effectiveTextDesign
        let measured = measuredTextBox(item)
        var automatic = item
        automatic.textBoxWidth = nil; automatic.textBoxHeight = nil
        automatic.textDesign = d
        automatic.textDesign?.autoWidth = true
        let defaultBox = measuredTextBox(automatic)
        let ratio = CGFloat(CanvasAspectRatio.value(project.canvas) ?? 1)
        let canvas = previewCanvas.width > 0 && previewCanvas.height > 0
            ? previewCanvas : CGSize(width: 1080 * ratio, height: 1080)
        let textHeight = OverlayArtwork.layout(for: item, in: canvas).size.height
        let centerY = CGFloat(item.y) * canvas.height
        let clipsVertically = textHeight >= canvas.height || centerY - textHeight / 2 < 0 || centerY + textHeight / 2 > canvas.height
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            textPositionPresets(item)
            Divider()
            designChoice(AppString.width.rawValue, [(AppString.autoFit.rawValue, "auto"), (AppString.custom.rawValue, "fixed")], value: d.autoWidth ? "auto" : "fixed") {
                value in
                updateTextDraft { target in
                    var design = target.effectiveTextDesign
                    design.autoWidth = value == "auto"
                    target.textDesign = design
                    target.textBoxWidth = value == "fixed" ? measured.textBoxWidth : nil
                }
            }
            if !d.autoWidth {
                textDesignSlider(AppString.boxWidthRelativeToCanvas.rawValue, value: item.textBoxWidth ?? measured.textBoxWidth ?? 0.84, range: 0.15...1,
                                 multiplier: 100, resetValue: defaultBox.textBoxWidth ?? 0.84) { value in updateTextDraft { $0.textBoxWidth = value } }
            }
            designChoice(AppString.height.rawValue, [(AppString.autoFit.rawValue, "auto"), (AppString.minimumHeight.rawValue, "fixed")], value: item.textBoxHeight == nil ? "auto" : "fixed") {
                value in updateTextDraft { $0.textBoxHeight = value == "auto" ? nil : measured.textBoxHeight }
            }
            if let height = item.textBoxHeight {
                textDesignSlider(AppString.boxHeightRelativeToCanvas.rawValue, value: height, range: 0.05...1,
                                 multiplier: 100, resetValue: defaultBox.textBoxHeight ?? 0.15) { value in updateTextDraft { $0.textBoxHeight = value } }
            }
            designChoice(AppString.wordWrap.rawValue, [(AppString.word.rawValue, "word"), (AppString.character.rawValue, "character"), (AppString.none.rawValue, "none")], value: d.wrapping) {
                value in updateTextDesign { $0.wrapping = value }
            }
            if clipsVertically {
                Label(AppString.contentOutsideTheCanvasIsClippedInTheOutput.localized, systemImage: "exclamationmark.triangle")
                    .font(.caption2).foregroundStyle(.orange)
            }
            Text(AppString.fontSizeIsPreservedCustomWidthSetsWrappingHeightGrowsWithThe_4f6ec4.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textOutlineDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Toggle(AppString.outline.localized, isOn: Binding(get: { item.outline == true }, set: { value in updateTextDraft { $0.outline = value } }))
                .tint(AppTheme.accent)
            if item.outline == true {
                designColor(AppString.outlineColor.rawValue, d, \.outlineColor, fallback: "000000")
                designValue(AppString.outlineThickness.rawValue, d, \.outlineWidth, 0...20, step: 0.1, multiplier: 1, format: "%.1f%%")
                designValue(AppString.outlineOpacity.rawValue, d, \.outlineOpacity, 0...1)
                Toggle(AppString.doubleOutline.localized, isOn: Binding(get: { d.secondOutline }, set: { value in updateTextDesign { $0.secondOutline = value } }))
                    .tint(AppTheme.accent)
                if d.secondOutline {
                    designColor(AppString.outerOutlineColor.rawValue, d, \.secondOutlineColor, fallback: "FFFFFF")
                    designValue(AppString.outerOutlineThickness.rawValue, d, \.secondOutlineWidth, 0...20, step: 0.1, multiplier: 1, format: "%.1f%%")
                }
            }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textShadowDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Toggle(AppString.shadow.localized, isOn: Binding(get: { item.textShadow == true }, set: { value in updateTextDraft { $0.textShadow = value } }))
                .tint(AppTheme.accent)
            if item.textShadow == true {
                designColor(AppString.shadowColor.rawValue, d, \.shadowColor, fallback: "000000")
                designValue(AppString.shadowOpacity.rawValue, d, \.shadowOpacity, 0...1)
                designValue(AppString.distance.rawValue, d, \.shadowDistance, 0...1.5)
                designValue(AppString.direction.rawValue, d, \.shadowDirection, -180...180, step: 1, multiplier: 1, format: "%.0f°")
                designValue(AppString.blur_e1b407.rawValue, d, \.shadowBlur, 0...1)
            }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textCurveDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            designChoice(AppString.curvedText.rawValue, [(AppString.bottom_8f2ea9.rawValue, "down"), (AppString.straight.rawValue, "flat"), (AppString.top_e0bebb.rawValue, "up"), (AppString.circle_5a3a07.rawValue, "circle")],
                         value: d.curveMode == "circle" ? "circle" : d.curvature < -0.001 ? "down" : d.curvature > 0.001 ? "up" : "flat") {
                value in updateTextDesign {
                    $0.curveMode = value == "circle" ? "circle" : "arch"
                    $0.curvature = value == "down" ? -0.6 : value == "up" ? 0.6 : 0
                }
            }
            if d.curveMode == "circle" {
                textDesignSlider(AppString.circleRadius.rawValue, value: d.circleRadius ?? 1, range: 1...3, multiplier: 100, resetValue: 1) {
                    value in updateTextDesign { $0.circleRadius = value }
                }
                Text(AppString.multipleLinesYouEnterFormConcentricCirclesTheCircleAndBoxExp_9a5752.localized)
                    .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            } else {
                designValue(AppString.curvature.rawValue, d, \.curvature, -1...1)
            }
            textDesignSlider(AppString.textAngle.rawValue, value: d.glyphTilt ?? 0, range: -45...45, step: 1, format: "%.0f°", resetValue: 0) {
                value in updateTextDesign { $0.glyphTilt = value }
            }
            Text(AppString.curvesLetterAnglesOutlinesAndGradientsCanBeCombined.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
            .padding(.top, EditorInlinePanelMetrics.contentTop)
    }

    var userTextPresets: [UserTextStylePreset] {
        (try? JSONDecoder().decode([UserTextStylePreset].self, from: textPresetData)) ?? []
    }

    func storeTextPresets(_ presets: [UserTextStylePreset]) {
        if let encoded = try? JSONEncoder().encode(presets) { textPresetData = encoded }
    }

    func saveCurrentTextPreset() {
        guard let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) else { return }
        let name = textPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var presets = userTextPresets
        presets.insert(UserTextStylePreset(name: String(name.prefix(40)), source: item, projectID: project.id), at: 0)
        storeTextPresets(Array(presets.prefix(60)))
    }

    func textUserPresetPanel(_ item: CanvasOverlay) -> some View {
        let presets = userTextPresets
        let captions = TextStyleBatchPolicy.captions(in: project.canvasOverlays, excluding: item.id)
        return VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack {
                Text(AppString.myStyles.localized).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { textPresetName = ""; showTextPresetName = true } label: {
                    Label(AppString.saveToMyStyles.localized, systemImage: "plus").frame(minHeight: 44)
                }.foregroundStyle(AppTheme.accent)
            }
            if presets.isEmpty {
                Text(AppString.saveTheCurrentFormattingToReuseInFutureProjects.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            } else {
                ForEach(presets) { preset in
                    HStack {
                        Button {
                            let style = preset.style(for: project.id)
                            updateTextDraft { target in
                                target.applyTextStyle(from: style)
                                target.textBoxWidth = style.textBoxWidth; target.textBoxHeight = style.textBoxHeight
                            }
                        } label: {
                            HStack {
                                Image(uiImage: OverlayArtwork.previewImage(for: preset.style(for: project.id),
                                    size: CGSize(width: 90, height: 48), fontSize: 18))
                                    .resizable().scaledToFit().frame(width: EditorPlatformUI.sample(64), height: EditorPlatformUI.sample(38))
                                Text(verbatim: preset.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Spacer()
                            }.frame(minHeight: 44)
                        }
                        Button {
                            storeTextPresets(userTextPresets.filter { $0.id != preset.id })
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.red).frame(width: 44, height: 44)
                        }.accessibilityLabel(AppString.deleteValuePreset.format( preset.name))
                    }
                }
            }
            Divider()
            Button {
                textBatchSelection = Set(captions.map(\.id)); showTextBatchSheet = true
            } label: {
                Label(AppString.applyStyleToOtherCaptions.localized, systemImage: "checklist")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
            }.disabled(captions.isEmpty)
            Text(AppString.appliesCurrentStyleToSelectedCaptionsContentDisplayTimePosit_d396f8.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textEditorLayout(size: CGSize) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        let typing = textUsesSoftwareKeyboardLayout
        // 입력 탭은 내용 높이만 차지하고 서식 패널의 사용자 비율은 유지합니다.
        let columns = max(12, Int(size.width / 12))
        let inputLines = min(3, max(1, titleDraft.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { count, line in
            count + max(1, Int(ceil(Double(line.count) / Double(columns))))
        }))
        let inputHeight = CGFloat(typing ? 142 : 194) + CGFloat(inputLines - 1) * 24 + (textDictation.lastError == nil ? 0 : 44)
        let contentFraction = Double(min(0.85, max(0.26, inputHeight / max(1, size.height))))
        let fraction = textTab == .input && !landscape
            ? (typing ? contentFraction : (textInputPortraitFraction ?? contentFraction))
            : (typing ? 0.65 : sharedDetailFraction(landscape: landscape))
        return EditorResizableSplit(size: size,
            storedFraction: fraction,
            defaultFraction: textTab == .input && !landscape ? contentFraction : sharedDetailDefault(landscape: landscape), label: AppString.textEditorPanelSize.rawValue,
            save: { fraction in
                if !typing && textTab == .input && !landscape { textInputPortraitFraction = Double(fraction) }
                else if !typing { saveSharedDetailFraction(fraction, landscape: landscape) }
            }, preview: AnyView(VStack(spacing: 0) {
                AnyView(preview).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: EditingPreviewSizeKey.self, value: proxy.size)
                    })
                if !typing { effectPreviewTransport }
            }), panel: AnyView(textModePanel(scrollOptions: true)))
    }

}


// 텍스트 편집과 자막 번역에서 동일한 색상 컨트롤을 사용합니다.
// 원본 유지/기본값의 의미와 프로젝트 반영 시점은 호출자가 결정합니다.
struct SharedTextColorControls: View {
    @Environment(\.locale) private var frameDisplayLocale
    let current: UIColor
    let transparent: Bool
    let selectedHex: String
    let resetLabel: String
    let isReset: Bool
    let onColor: (String) -> Void
    let onHex: () -> Void
    let onReset: () -> Void

    var body: some View {
        let _ = frameDisplayLocale
        HStack(spacing: 10) {
            ColorPicker(AppString.custom.localized, selection: Binding(
                get: { Color(uiColor: transparent ? UIColor.white : current.withAlphaComponent(1)) },
                set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) { onColor(hex) }
                }), supportsOpacity: false)
                .font(.system(size: 12, weight: .medium))
            Button(action: onHex) {
                Text(verbatim: transparent ? "HEX" : "#\(selectedHex)").font(.system(size: 11, design: .monospaced))
                    .padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).accessibilityLabel(AppString.enterHexColor.localized)
            Button(action: onReset) {
                Text(FrameLocalization.text(resetLabel)).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isReset ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(minHeight: 36)
            }.buttonStyle(.plain)
                .accessibilityAddTraits(isReset ? .isSelected : [])
        }.padding(.horizontal, 12)
    }
}

struct SharedTextColorSwatches: View {
    @Environment(\.locale) private var frameDisplayLocale
    static let palette = [
        "FFFFFF", "FAFAFA", "E7E7E7", "B9B9B9", "808080", "414141", "1F1F1F", "000000",
        "FF334F", "FF5E75", "C9184A", "8B1538", "FF8C42", "FFB36B",
        "FFCD38", "FFE88A", "9ACD32", "D9F99D", "73DC82", "1D9A58",
        "2DD4BF", "0D9488", "64D9FF", "0891B2", "58A6FF", "2563EB",
        "1E3A8A", "7190FF", "B48BFF", "7C3AED", "5835BC", "5730BA", "A855C7", "05668D",
        "FF8BD4", "DB2777", "F5D3BD", "D6A678", "885B42", "4B3126"
    ]
    let selectedHex: String?
    let label: String
    var allowsTransparent = false
    var transparent = false
    let onColor: (String) -> Void
    var onTransparent: () -> Void = {}

    var body: some View {
        let _ = frameDisplayLocale
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(38), spacing: 5), GridItem(.fixed(38), spacing: 5)], spacing: 7) {
                if allowsTransparent {
                    Button(action: onTransparent) {
                        ZStack {
                            Circle().fill(AppTheme.elevated)
                            Image(systemName: "nosign").font(.system(size: 18, weight: .medium)).foregroundStyle(AppTheme.primaryText)
                        }.frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(transparent ? AppTheme.accent : AppTheme.line, lineWidth: transparent ? 2 : 1))
                    }.buttonStyle(.plain).accessibilityLabel(AppString.noBackground.localized)
                        .accessibilityAddTraits(transparent ? .isSelected : []).id("transparent")
                }
                ForEach(Self.palette, id: \.self) { hex in
                    let selected = !transparent && selectedHex == hex
                    Button { onColor(hex) } label: {
                        Circle().fill(Color(uiColor: OverlayArtwork.color(hex: hex) ?? .white))
                            .frame(width: 31, height: 31)
                            .overlay(Circle().strokeBorder(AppTheme.secondaryText.opacity(0.4), lineWidth: 1))
                            .padding(3)
                            .overlay(Circle().strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 2))
                    }.buttonStyle(.plain).accessibilityLabel(FrameLocalization.text(label) + " #" + hex)
                        .accessibilityAddTraits(selected ? .isSelected : []).id(hex)
                }
            }.scrollTargetLayout().padding(.horizontal, 12)
        }
    }
}


// The advanced color controls reuse the same palette, custom color and HEX controls.
private struct TextDesignColorField: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    let hex: String
    let fallback: String
    let change: (String) -> Void
    @State private var showHex = false
    @State private var hexDraft = ""

    var body: some View {
        let _ = frameDisplayLocale
        VStack(alignment: .leading, spacing: 6) {
            Text(FrameLocalization.text(title)).font(.system(size: 12, weight: .semibold))
            SharedTextColorControls(current: OverlayArtwork.color(hex: hex) ?? .white,
                transparent: false, selectedHex: hex, resetLabel: AppString.defaultText.rawValue, isReset: hex == fallback,
                onColor: change, onHex: { hexDraft = hex; showHex = true }, onReset: { change(fallback) })
            SharedTextColorSwatches(selectedHex: hex, label: title, allowsTransparent: false, transparent: false,
                                   onColor: change, onTransparent: {})
                .frame(height: 83)
        }.alert(AppString.valueHexColor.format( FrameLocalization.text(title)), isPresented: $showHex) {
            TextField("RRGGBB", text: $hexDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(AppString.cancel.localized, role: .cancel) {}
            Button(AppString.apply.localized) { if let value = OverlayArtwork.normalizedHex(hexDraft) { change(value) } }
                .disabled(OverlayArtwork.normalizedHex(hexDraft) == nil)
        }
    }
}

private struct TextStyleBatchSheet: View {
    @Environment(\.locale) private var frameDisplayLocale
    let items: [CanvasOverlay]
    @Binding var selection: Set<UUID>
    let apply: () -> Void
    let cancel: () -> Void

    var body: some View {
        let _ = frameDisplayLocale
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: AppString.applyCaptionFormattingInBulk.rawValue, subtitle: AppString.valueSelected_01a3ea.format( selection.count)) {
                EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue, action: cancel)
            } trailing: {
                EditorHeaderActionButton(.confirm, label: AppString.apply.rawValue, action: apply).disabled(selection.isEmpty)
            }
            HStack {
                Button(AppString.selectAll.localized) { selection = Set(items.map(\.id)) }
                Spacer()
                Button(AppString.deselectAll.localized) { selection.removeAll() }
            }.font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent).padding()
            List(items) { item in
                Button {
                    if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
                } label: {
                    HStack {
                        Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selection.contains(item.id) ? AppTheme.accent : AppTheme.secondaryText)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.text ?? "").lineLimit(2)
                            Text(verbatim: (item.visibleFrom ?? 0).timeLabel + " · " + FrameLocalization.text(item.subtitleRole == "translation" ? AppString.translation.rawValue : AppString.captions.rawValue))
                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        }
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.listStyle(.plain)
            Text(AppString.confirmInTheEditorToSaveToTheProject.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText).padding()
        }.background(AppTheme.background)
    }
}
