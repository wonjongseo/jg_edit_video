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
enum SharedTextTool: String, CaseIterable, Identifiable {
    case input = "입력", style = "스타일", font = "글꼴", color = "색상", background = "배경"
    case spacing = "간격", outline = "외곽선", shadow = "그림자", placement = "텍스트 상자", advanced = "고급", animation = "애니메이션"
    var id: String { rawValue }
    func displayTitle(editingExisting: Bool) -> String {
        self == .input && editingExisting ? "수정" : rawValue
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

    func beginTextMode(_ existing: CanvasOverlay?, tab: String = "입력") {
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
        if existing == nil { project.overlays = project.canvasOverlays + [item] }
        editingOverlay = item.id
        overlaySelection = item.id
        selectedTrack = .overlay(item.id)
        titleDraft = item.text ?? ""
        project.overlays = project.canvasOverlays
        activeTool = "텍스트"
        textTab = tab
        textColorTarget = tab == "배경" ? "배경색" : "글자색"
        textPaddingDetailed = false
        animationTab = browseMemory.textAnimationTab
        restartOverlayAnimationPreview()
        pipSelection = nil
        textMode = true
        let range = item.interval(duration: project.duration)
        if !item.isVisible(at: playhead, duration: project.duration) || playhead >= project.duration { seek(to: range.lowerBound) }
        textFocused = tab == "입력"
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
            project.overlays = textModeOriginal
            history = textModeHistory; redoHistory = textModeRedo
            if final != textModeOriginal {
                pushUndo()
                if let item = final.first(where: { $0.id == editingOverlay }) {
                    let original = textModeOriginal.first { $0.id == item.id }
                    if original?.fontName != item.fontName || original?.fontFile != item.fontFile {
                        let font = TextFontChoice(title: item.fontName ?? "시스템", name: item.fontName, file: item.fontFile)
                        rememberRecent(font.id, scope: .font)
                    }
                    rememberOverlayAnimations(item, original: original, sticker: false)
                }
            }
            project.overlays = final
        }
        textMode = false; editingOverlay = nil; textPreviousSelection = nil
        contextualMoreTrack = nil
        persist()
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
                        catch { showEditorSnackbar(FrameLocalization.format("재생 오디오 준비 실패: %@", error.localizedDescription), icon: "speaker.slash") }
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
        .accessibilityLabel(FrameLocalization.text(textDictation.isBusy ? "음성 입력 중지" : "음성으로 텍스트 입력"))
        .accessibilityIdentifier("editor.textDictation.microphone")
    }

    private var textDictationInputField: some View {
        Group {
            if textDictation.isBusy {
                // 키보드 편집은 잠그되, 실시간 음성 결과는 일반 Text로 직접 렌더링합니다.
                Text(titleDraft.isEmpty ? FrameLocalization.text("여기에 입력") : titleDraft)
                    .foregroundStyle(titleDraft.isEmpty ? AppTheme.secondaryText : Color.primary)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("여기에 입력", text: Binding(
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
        .padding(12)
        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("editor.textDictation.input")
    }

    private var textDictationLanguageControls: some View {
        HStack(spacing: 8) {
            Text(textDictation.phase == .listening ? FrameLocalization.text("듣는 중…") :
                 textDictation.phase == .preparing ? textDictation.preparationStatus :
                 textDictation.phase == .finishing ? FrameLocalization.text("마지막 음성 인식 중…") : FrameLocalization.text("말해서 텍스트 입력"))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                .accessibilityIdentifier("editor.textDictation.status")
            Spacer()
            Button {
                textFocused = false
                showTextDictationLanguagePicker = true
            } label: {
                Label(textDictationLanguage.isEmpty ? FrameLocalization.text("시스템 언어") :
                      Locale.current.localizedString(forIdentifier: textDictationLanguage) ?? textDictationLanguage,
                      systemImage: "globe")
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(AppTheme.accent).frame(minHeight: 44)
            }
            .disabled(textDictation.isBusy)
            .accessibilityIdentifier("editor.textDictation.language")
        }
        .padding(.horizontal, 12)
        .sheet(isPresented: $showTextDictationLanguagePicker) {
            TextDictationLanguagePicker(selection: $textDictationLanguage) {
                textDictation.clearError()
            }
        }
    }

    func textModePanel(scrollOptions: Bool = false) -> some View {
        let editingExisting = textModeOriginal.contains { $0.id == editingOverlay }
        return VStack(spacing: 0) {
            EditorWorkspaceHeader(title: textTab == "입력" ? (editingExisting ? "텍스트 수정" : "텍스트 입력") : textTab, subtitle: "텍스트 및 자막") {
                EditorHeaderActionButton(.cancel, label: "텍스트 편집 취소") { finishTextMode(save: false) }
            } trailing: {
                EditorHeaderActionButton(.confirm, label: "텍스트 편집 완료") { finishTextMode(save: true) }
            }
            Divider()
            // 입력 중에는 키보드 공간을 확보하고 나머지 도구는 닫을 때 복원합니다.
            if !textUsesSoftwareKeyboardLayout {
            ScrollViewReader { tabs in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: EditorInlinePanelMetrics.buttonSpacing) {
                    ForEach(SharedTextTool.allCases) { tool in
                        EditorControlTab(title: tool.displayTitle(editingExisting: editingExisting), icon: tool.displayIcon(editingExisting: editingExisting), selected: textTab == tool.rawValue) {
                            textTab = tool.rawValue
                            textColorTarget = tool == .background ? "배경색" : "글자색"
                            textFocused = tool == .input
                            if tool == .animation {
                                restartOverlayAnimationPreview()
                                if let range = detailPlaybackRange, !range.contains(playhead) { seek(to: range.lowerBound) }
                            }
                        }.frame(minWidth: EditorPlatformUI.control(74, 94)).id(tool.rawValue)
                    }
                }.scrollTargetLayout().padding(.horizontal, 10).padding(.vertical, 4)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.tabs"),
                                   validIDs: SharedTextTool.allCases.map(\.rawValue), anchor: .leading)
              .onAppear { DispatchQueue.main.async { tabs.scrollTo(textTab) } }
              .onChange(of: textTab) { _, tab in tabs.scrollTo(tab) }
            }
            Divider()
            }
            if textTab == "입력" {
                ScrollView {
                HStack(alignment: .top, spacing: 8) {
                    textDictationInputField
                    textDictationButton
                }.padding(.horizontal, 12).padding(.top, 12)
                textDictationLanguageControls
                if let message = textDictation.lastError {
                    Text(FrameLocalization.text(message))
                        .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .accessibilityIdentifier("editor.textDictation.error")
                }
                if textUsesSoftwareKeyboardLayout {
                    Button("키보드 닫기") { textFocused = false }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.accent).frame(minHeight: 44)
                }
                }.scrollIndicators(.visible)
            } else if let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                textDesignResetRow
                if scrollOptions {
                    ScrollView(.vertical, showsIndicators: true) { textFormatOptions(item) }
                        .id(textTab == "애니메이션" ? textTab + ":" + animationTab : textTab)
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
        .alert("사용자 지정 색상", isPresented: $showTextHexEditor) {
            TextField("RRGGBB", text: $textHexDraft)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("취소", role: .cancel) {}
            Button("적용") {
                if let hex = OverlayArtwork.normalizedHex(textHexDraft) {
                    applyTextColor(hex, background: textColorTarget == "배경색")
                }
            }.disabled(OverlayArtwork.normalizedHex(textHexDraft) == nil)
        } message: {
            Text("6자리 HEX 색상 코드를 입력하세요. 예: #FF6347")
        }
        .alert("스타일 프리셋 저장", isPresented: $showTextPresetName) {
            TextField("프리셋 이름", text: $textPresetName)
            Button("취소", role: .cancel) {}
            Button("저장") { saveCurrentTextPreset() }
                .disabled(textPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("텍스트 내용과 타이밍은 저장하지 않습니다. 가져온 글꼴은 원본 프로젝트에서만 재사용됩니다.")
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
                Text(LocalizedStringKey(label)).font(.system(size: EditorPlatformUI.label(11), weight: selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10).frame(minWidth: EditorPlatformUI.sample(58), minHeight: EditorPlatformUI.sample(58))
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
            .background(selected ? AppTheme.accent.opacity(0.12) : AppTheme.elevated,
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityLabel(Text(LocalizedStringKey(label)))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func textFormatOptions(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            if textTab == "스타일" {
                textStylePanel(item).id("style")
            } else if textTab == "색상" {
                textColorOptions(item).id("colors")
                textForegroundDesignPanel(item).id("foreground.design")
            } else if textTab == "글꼴" {
                textFontOptions(item).id("fonts")
                textFontDesignPanel(item).id("font.design")
            } else if textTab == "배경" {
                textColorOptions(item).id("background.colors")
                textBackgroundDesignPanel(item).id("background.design")
            } else if textTab == "간격" || textTab == "정렬" {
                textSpacingDesignPanel(item).id("spacing.design")
            } else if textTab == "외곽선" {
                textOutlineDesignPanel(item).id("outline.design")
            } else if textTab == "그림자" {
                textShadowDesignPanel(item).id("shadow.design")
            } else if textTab == "텍스트 상자" {
                textBoxDesignPanel(item).id("box.design")
            } else if textTab == "고급" {
                textCurveDesignPanel(item).id("curve.design")
            } else {
                if textTab == "애니메이션" {
                    HStack(spacing: 6) {
                        ForEach([("인", "시작"), ("아웃", "종료"), ("루프", "반복")], id: \.0) { value, label in
                            textSegment(label, selected: animationTab == value) {
                                animationTab = value
                                browseMemory.textAnimationTab = value
                                restartOverlayAnimationPreview()
                            }
                        }
                    }.padding(.horizontal, 12).padding(.top, 8).id("animation.tabs")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        switch textTab {
                        case "정렬": textAlignmentOptions(item)
                        case "애니메이션": textAnimationOptions(item)
                        default: EmptyView()
                        }
                    }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.options", category: textTab == "애니메이션" ? animationTab : textTab), anchor: .leading).id("options")
                if textTab == "애니메이션" {
                    textAnimationTiming(item).id("timing")
                    replayOverlayAnimationButton.id("animation.replay")
                    Button("저장 후 키프레임 편집",systemImage:"diamond") {
                        let id = item.id
                        finishTextMode(save:true)
                        beginMotionEditor(target: .overlay(id))
                    }.font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                      .disabled(titleDraft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || item.locked == true)
                }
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
                textFormatToggle("밑줄", icon: "underline", selected: item.isUnderlined == true) {
                    updateTextDraft { $0.isUnderlined = !($0.isUnderlined ?? false) }
                }
                textFormatToggle("기울임", icon: "italic", selected: item.isItalic == true) {
                    updateTextDraft { $0.isItalic = !($0.isItalic ?? false) }
                }
                textFormatToggle("취소선", icon: "strikethrough", selected: item.textDesign?.strike == true) {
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
                Text(LocalizedStringKey(label)).font(.system(size: 10, weight: .medium)).lineLimit(1)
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
        let background = textColorTarget == "배경색"
        let current = background ? OverlayArtwork.textBackgroundBaseColor(for: item) : OverlayArtwork.textForegroundColor(for: item)
        let selectedHex = OverlayArtwork.hexString(for: current) ?? "FFFFFF"
        let transparent = background && current.cgColor.alpha == 0
        let isDefault = background ? item.textBackground == nil && item.textBackgroundOpacity == nil : item.textColor == nil
        return VStack(spacing: 8) {
            textColorControls(background: background, current: current, transparent: transparent, selectedHex: selectedHex, isDefault: isDefault)
            textColorSwatches(background: background, transparent: transparent, selectedHex: selectedHex)

            if background && !transparent {
                HStack(spacing: 10) {
                    Text("배경 불투명도").font(.system(size: 12, weight: .medium))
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
            resetLabel: "기본값", isReset: isDefault, onColor: { applyTextColor($0, background: background) },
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
        SharedTextColorSwatches(selectedHex: transparent ? nil : selectedHex, label: textColorTarget,
            allowsTransparent: background, transparent: transparent,
            onColor: { applyTextColor($0, background: background) },
            onTransparent: { updateTextDraft { $0.textBackground = "transparent"; $0.textBackgroundOpacity = nil } })
            .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.colors", category: textColorTarget), anchor: .leading)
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
                    Label("모든 글꼴", systemImage: "list.bullet").font(.system(size: 12, weight: .semibold))
                        .frame(minHeight: 40)
                }.foregroundStyle(AppTheme.primaryText)
                Spacer()
                Button { beginFontImport(for: item) } label: {
                    Label("글꼴 가져오기", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10)
                        .frame(minHeight: 40).foregroundStyle(AppTheme.accent)
                        .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                }.accessibilityHint("TTF 또는 OTF 파일 선택")
            }.padding(.horizontal, 12).padding(.top, 4)
            if let name = item.fontName, item.fontFile != nil {
                let title = importedTextFonts.first(where: { $0.matches(item) })?.title ?? name
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                    Text("가져온 글꼴 · \(title)").lineLimit(1)
                    Spacer(minLength: 0)
                }.font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
                if ProjectFont.hasMissingLetterGlyphs(in: item.text ?? "", fontName: name) {
                    Label("이 글꼴에 없는 문자(예: 한글)는 시스템 글꼴로 표시될 수 있어요.", systemImage: "info.circle")
                        .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(quickTextFonts(item)) { choice in
                        textOption(choice.title, selected: choice.matches(item), action: { selectTextFont(choice) }) {
                            Text("Aa가").font(choice.name.map { Font.custom($0, size: 21) } ?? Font.system(size: 21, weight: .bold))
                                .lineLimit(1)
                        }.frame(maxWidth: 140).id(choice.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.fonts"), validIDs: quickTextFonts(item).map(\.id), anchor: .leading)
        }
    }

    @ViewBuilder
    func textAlignmentOptions(_ item: CanvasOverlay) -> some View {
        ForEach([("왼쪽", "left", "text.alignleft"), ("가운데", "center", "text.aligncenter"),
                 ("오른쪽", "right", "text.alignright")], id: \.1) { label, value, icon in
            textOption(label, selected: (item.textAlignment ?? "center") == value, action: {
                updateTextDraft { $0.textAlignment = value }
            }) { Image(systemName: icon).font(.system(size: 20)) }.id(value)
        }
    }

    @ViewBuilder
    func textAnimationOptions(_ item: CanvasOverlay) -> some View {
        let transitionChoices: [(String, String, String)] = [
            ("없음", "none", "nosign"), ("페이드", "fade", "circle.lefthalf.filled"),
            ("확대", "zoom", "arrow.up.left.and.arrow.down.right"), ("축소", "shrink", "arrow.down.right.and.arrow.up.left"),
            ("줌 페이드", "zoomFade", "sparkles"), ("팝", "pop", "burst"),
            ("왼쪽", "left", "arrow.left"), ("오른쪽", "right", "arrow.right"),
            ("위", "up", "arrow.up"), ("아래", "down", "arrow.down"),
            ("좌상단", "diagonalUp", "arrow.up.left"), ("우하단", "diagonalDown", "arrow.down.right"),
            ("회전", "spin", "arrow.clockwise"), ("기울이기", "tilt", "rotate.right"),
            ("바운스", "bounceIn", "arrow.up.and.down")
        ]
        let loopChoices: [(String, String, String)] = [
            ("없음", "none", "nosign"), ("두근", "pulse", "heart"), ("둥실", "float", "waveform.path"),
            ("깜빡", "blink", "sparkles"), ("흔들기", "shake", "arrow.left.and.right"),
            ("스윙", "swing", "rotate.left"), ("바운스", "bounce", "arrow.up.and.down"),
            ("호흡", "breathe", "circle.dotted"), ("좌우 이동", "drift", "arrow.left.and.right.circle"),
            ("회전", "rotate", "arrow.clockwise"), ("심장박동", "heartbeat", "waveform.path.ecg"),
            ("떨림", "wiggle", "waveform")
        ]
        let current = animationTab == "인" ? item.animationIn : animationTab == "아웃" ? item.animationOut : item.animationLoop
        let choices = animationTab == "루프" ? loopChoices : transitionChoices
        let scope: EditorRecentUsage.Scope = stickerMode
            ? (animationTab == "인" ? .stickerIn : animationTab == "아웃" ? .stickerOut : .stickerLoop)
            : (animationTab == "인" ? .textIn : animationTab == "아웃" ? .textOut : .textLoop)
        let recent = EditorRecentUsage.ordered(choices, ids: recentIDs(scope), id: { $0.1 })
        let ordered = EditorRecentUsage.prioritized(choices, ids: recentIDs(scope), id: { $0.1 })
        if !recent.isEmpty {
            Text("최근 사용").font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.secondaryText)
        }
        ForEach(ordered, id: \.1) { label, value, icon in
            if !recent.isEmpty, value == ordered.dropFirst(recent.count).first?.1 {
                Divider().frame(height: 38)
                Text("전체").font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.secondaryText)
            }
            textOption(label, selected: (current ?? "none") == value, action: {
                let selected = value == "none" ? nil : value
                updateOverlayDraft { overlay in
                    overlay.animationReference = nil
                    if animationTab == "인" { overlay.animationIn = selected }
                    else if animationTab == "아웃" { overlay.animationOut = selected }
                    else { overlay.animationLoop = selected }
                }
                restartOverlayAnimationPreview()
            }) { Image(systemName: icon).font(.system(size: 19)) }.id(value)
        }
    }

    func textAnimationTiming(_ item: CanvasOverlay) -> some View {
        let loop = animationTab == "루프"
        let entering = animationTab == "인"
        let current = loop ? item.animationLoop : entering ? item.animationIn : item.animationOut
        let interval = item.interval(duration: project.duration)
        let limit = min(2, max(0.001, interval.upperBound - interval.lowerBound) / 2)
        let minimum = min(0.1, limit)
        let value = loop ? OverlayAnimationState.loopSpeed(for: item) : OverlayAnimationState.span(for: item, duration: project.duration, entering: entering, useReference: false)
        return textDesignSlider(loop ? "반복 속도" : "효과 길이", value: value,
            range: loop ? 0.5...2.0 : minimum...max(minimum + 0.00001, limit),
            step: loop ? 0.01 : min(0.01, max(0.00001, limit - minimum)),
            format: loop ? "%.2f×" : "%.2f초", resetValue: loop ? 1 : min(0.5, limit)) { next in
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
        let safe = TextDesign.bound(value, range)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(LocalizedStringKey(label)).font(.system(size: 12, weight: .medium))
                Spacer()
                EditorNumericValueButton(label: label, value: safe, range: range, format: format,
                                         multiplier: multiplier, resetValue: resetValue, onChange: change)
            }
            Slider(value: Binding(get: { safe }, set: change), in: range, step: step)
                .tint(AppTheme.accent).accessibilityLabel(Text(LocalizedStringKey(label)))
        }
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
            Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .semibold))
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
        case "글꼴":
            designReset { updateTextDesign { $0.fontScale = 1; $0.weight = "original" } }
        case "색상":
            designReset { updateTextDesign { $0.fillOpacity = 1; $0.textGradient = false; $0.textGradientEnd = "FFB36B"; $0.textGradientAngle = 0 } }
        case "배경":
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
        case "간격", "정렬":
            designReset { updateTextDraft { $0.letterSpacing = nil; $0.lineSpacing = nil; $0.textAlignment = nil; $0.textDesign?.verticalAlignment = "center" } }
        case "외곽선":
            designReset {
                updateTextDraft { $0.outline = nil; $0.textDesign?.outlineColor = "000000"; $0.textDesign?.outlineWidth = 3
                    $0.textDesign?.outlineOpacity = 1; $0.textDesign?.secondOutline = false
                    $0.textDesign?.secondOutlineColor = "FFFFFF"; $0.textDesign?.secondOutlineWidth = 4 }
            }
        case "그림자":
            designReset {
                updateTextDraft { $0.textShadow = nil; $0.textDesign?.shadowColor = "000000"; $0.textDesign?.shadowOpacity = 0.8
                    $0.textDesign?.shadowDistance = 0.1; $0.textDesign?.shadowDirection = 53; $0.textDesign?.shadowBlur = 0.12 }
            }
        case "텍스트 상자":
            designReset {
                updateTextDraft { target in
                    target.textBoxWidth = nil; target.textBoxHeight = nil
                    target.textDesign?.autoWidth = true; target.textDesign?.wrapping = "word"
                    if target.textDesign == nil { target.textDesign = target.effectiveTextDesign }
                }
            }
        case "고급":
            designReset { updateTextDesign { $0.curvature = 0; $0.curveMode = nil; $0.circleRadius = nil; $0.glyphTilt = nil } }
        case "스타일":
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
            designValue("글자 크기", d, \.fontScale, 0.25...3)
            designChoice("글꼴 굵기", [("기본", "original"), ("보통", "regular"), ("중간", "medium"), ("굵게", "bold"), ("매우 굵게", "heavy")], value: d.weight) {
                value in updateTextDesign { $0.weight = value }
            }
            Text("가져온 글꼴의 굵기는 해당 글꼴이 지원하는 경우에만 변경됩니다.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textForegroundDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            designValue("글자 불투명도", d, \.fillOpacity, 0...1)
            Toggle("글자 그라데이션", isOn: Binding(get: { d.textGradient }, set: { value in updateTextDesign { $0.textGradient = value } }))
                .tint(AppTheme.accent)
            if d.textGradient {
                designColor("그라데이션 끝 색상", d, \.textGradientEnd, fallback: "FFB36B")
                designValue("그라데이션 각도", d, \.textGradientAngle, -180...180, step: 1, multiplier: 1, format: "%.0f°")
            }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textBackgroundDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            designChoice("배경 영역", [("상자", "box"), ("내용", "tight"), ("줄 단위", "lines")], value: d.backgroundRegion) {
                value in updateTextDesign { $0.backgroundRegion = value }
            }
            Text("고정 상자는 내부 여백이 바뀌며, 내용·줄 단위 배경에서는 배경의 폭도 함께 변합니다.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            designChoice("패딩 조절 · 기준 크기", [("기본", "basic"), ("상세", "detail")],
                         value: textPaddingDetailed ? "detail" : "basic") { textPaddingDetailed = $0 == "detail" }
            if textPaddingDetailed {
                designValue("위 여백", d, \.paddingTop, 0...3)
                designValue("아래 여백", d, \.paddingBottom, 0...3)
                designValue("왼쪽 여백", d, \.paddingLeft, 0...3)
                designValue("오른쪽 여백", d, \.paddingRight, 0...3)
            } else {
                textDesignSlider("가로 여백", value: (d.paddingLeft + d.paddingRight)/2, range: 0...3, multiplier: 100, resetValue: TextDesign().paddingLeft) {
                    value in updateTextDesign { $0.paddingLeft = value; $0.paddingRight = value }
                }
                textDesignSlider("세로 여백", value: (d.paddingTop + d.paddingBottom)/2, range: 0...3, multiplier: 100, resetValue: TextDesign().paddingTop) {
                    value in updateTextDesign { $0.paddingTop = value; $0.paddingBottom = value }
                }
            }
            designValue("모서리 둥글기", d, \.corner, 0...3)
            textBackgroundBorderPanel(d)
            textBackgroundGradientPanel(d)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textBackgroundBorderPanel(_ d: TextDesign) -> some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Divider()
            Text("배경 테두리").font(.system(size: 12, weight: .semibold))
            designValue("두께 · 글자 크기 기준", d, \.borderWidth, 0...0.5, step: 0.005, multiplier: 100, format: "%.1f%%")
            Text("테두리는 배경 안쪽으로 그려지며 글자 크기와 배경 크기는 유지됩니다.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            if d.borderWidth > 0 {
                designColor("테두리 색상", d, \.borderColor, fallback: "FFFFFF")
                designValue("테두리 불투명도", d, \.borderOpacity, 0...1)
            }
        }
    }

    func textBackgroundGradientPanel(_ d: TextDesign) -> some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Divider()
            Toggle("배경 그라데이션", isOn: Binding(get: { d.backgroundGradient }, set: { value in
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
                designColor("그라데이션 끝 색상", d, \.backgroundGradientEnd, fallback: "7C4DFF")
                designValue("그라데이션 각도", d, \.backgroundGradientAngle, -180...180, step: 1, multiplier: 1, format: "%.0f°")
            }
        }
    }

    func textSpacingDesignPanel(_ item: CanvasOverlay) -> some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            textDesignSlider("자간", value: item.letterSpacing ?? 0, range: -10...30, step: 0.1,
                             format: "%.1f", resetValue: 0) { value in updateTextDraft { $0.letterSpacing = value; if $0.textDesign == nil { $0.textDesign = $0.effectiveTextDesign } } }
            textDesignSlider("행간", value: item.lineSpacing ?? 0, range: 0...30, step: 0.1,
                             format: "%.1f", resetValue: 0) { value in updateTextDraft { $0.lineSpacing = value; if $0.textDesign == nil { $0.textDesign = $0.effectiveTextDesign } } }
            designChoice("가로 정렬", [("왼쪽", "left"), ("가운데", "center"), ("오른쪽", "right")],
                         value: item.textAlignment ?? "center") { value in updateTextDraft { $0.textAlignment = value } }
            designChoice("세로 정렬", [("위", "top"), ("가운데", "center"), ("아래", "bottom")],
                         value: item.textDesign?.verticalAlignment ?? "center") { value in updateTextDesign { $0.verticalAlignment = value } }
            Text("세로 정렬은 최소 높이를 지정했을 때 여유 공간을 조절합니다.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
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
            designChoice("너비", [("자동 맞춤", "auto"), ("사용자 지정", "fixed")], value: d.autoWidth ? "auto" : "fixed") {
                value in
                updateTextDraft { target in
                    var design = target.effectiveTextDesign
                    design.autoWidth = value == "auto"
                    target.textDesign = design
                    target.textBoxWidth = value == "fixed" ? measured.textBoxWidth : nil
                }
            }
            if !d.autoWidth {
                textDesignSlider("상자 너비 · 캔버스 기준", value: item.textBoxWidth ?? measured.textBoxWidth ?? 0.84, range: 0.15...1,
                                 multiplier: 100, resetValue: defaultBox.textBoxWidth ?? 0.84) { value in updateTextDraft { $0.textBoxWidth = value } }
            }
            designChoice("높이", [("자동 맞춤", "auto"), ("최소 높이", "fixed")], value: item.textBoxHeight == nil ? "auto" : "fixed") {
                value in updateTextDraft { $0.textBoxHeight = value == "auto" ? nil : measured.textBoxHeight }
            }
            if let height = item.textBoxHeight {
                textDesignSlider("상자 높이 · 캔버스 기준", value: height, range: 0.05...1,
                                 multiplier: 100, resetValue: defaultBox.textBoxHeight ?? 0.15) { value in updateTextDraft { $0.textBoxHeight = value } }
            }
            designChoice("자동 줄바꿈", [("단어", "word"), ("문자", "character"), ("없음", "none")], value: d.wrapping) {
                value in updateTextDesign { $0.wrapping = value }
            }
            if clipsVertically {
                Label("캔버스 밖은 출력에서 잘립니다.", systemImage: "exclamationmark.triangle")
                    .font(.caption2).foregroundStyle(.orange)
            }
            Text("글자 크기는 유지됩니다. 사용자 지정 너비는 줄바꿈 기준이며, 높이는 내용에 맞게 늘어납니다. 캔버스 밖은 출력에서 잘립니다.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textOutlineDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Toggle("외곽선", isOn: Binding(get: { item.outline == true }, set: { value in updateTextDraft { $0.outline = value } }))
                .tint(AppTheme.accent)
            if item.outline == true {
                designColor("외곽선 색상", d, \.outlineColor, fallback: "000000")
                designValue("외곽선 두께", d, \.outlineWidth, 0...20, step: 0.1, multiplier: 1, format: "%.1f%%")
                designValue("외곽선 불투명도", d, \.outlineOpacity, 0...1)
                Toggle("이중 외곽선", isOn: Binding(get: { d.secondOutline }, set: { value in updateTextDesign { $0.secondOutline = value } }))
                    .tint(AppTheme.accent)
                if d.secondOutline {
                    designColor("바깥 외곽선 색상", d, \.secondOutlineColor, fallback: "FFFFFF")
                    designValue("바깥 외곽선 두께", d, \.secondOutlineWidth, 0...20, step: 0.1, multiplier: 1, format: "%.1f%%")
                }
            }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textShadowDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Toggle("그림자", isOn: Binding(get: { item.textShadow == true }, set: { value in updateTextDraft { $0.textShadow = value } }))
                .tint(AppTheme.accent)
            if item.textShadow == true {
                designColor("그림자 색상", d, \.shadowColor, fallback: "000000")
                designValue("그림자 불투명도", d, \.shadowOpacity, 0...1)
                designValue("거리", d, \.shadowDistance, 0...1.5)
                designValue("방향", d, \.shadowDirection, -180...180, step: 1, multiplier: 1, format: "%.0f°")
                designValue("흐림", d, \.shadowBlur, 0...1)
            }
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textCurveDesignPanel(_ item: CanvasOverlay) -> some View {
        let d = item.textDesign ?? TextDesign()
        return VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            designChoice("곡선 텍스트", [("아래", "down"), ("직선", "flat"), ("위", "up"), ("원형", "circle")],
                         value: d.curveMode == "circle" ? "circle" : d.curvature < -0.001 ? "down" : d.curvature > 0.001 ? "up" : "flat") {
                value in updateTextDesign {
                    $0.curveMode = value == "circle" ? "circle" : "arch"
                    $0.curvature = value == "down" ? -0.6 : value == "up" ? 0.6 : 0
                }
            }
            if d.curveMode == "circle" {
                textDesignSlider("원형 반경", value: d.circleRadius ?? 1, range: 1...3, multiplier: 100, resetValue: 1) {
                    value in updateTextDesign { $0.circleRadius = value }
                }
                Text("직접 입력한 여러 줄은 동심원으로 배치됩니다. 원형과 상자는 글자 크기에 맞춰 확장됩니다.")
                    .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            } else {
                designValue("곡률", d, \.curvature, -1...1)
            }
            textDesignSlider("글자 각도", value: d.glyphTilt ?? 0, range: -45...45, step: 1, format: "%.0f°", resetValue: 0) {
                value in updateTextDesign { $0.glyphTilt = value }
            }
            Text("곡선, 글자 각도, 외곽선 및 그라데이션을 함께 사용할 수 있습니다.")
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
                Text("내 스타일").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { textPresetName = ""; showTextPresetName = true } label: {
                    Label("내 스타일에 저장", systemImage: "plus").frame(minHeight: 44)
                }.foregroundStyle(AppTheme.accent)
            }
            if presets.isEmpty {
                Text("현재 서식을 저장하면 다음 프로젝트에서도 사용할 수 있어요.")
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
                                Text(preset.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Spacer()
                            }.frame(minHeight: 44)
                        }
                        Button {
                            storeTextPresets(userTextPresets.filter { $0.id != preset.id })
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.red).frame(width: 44, height: 44)
                        }.accessibilityLabel(FrameLocalization.format("%@ 프리셋 삭제", preset.name))
                    }
                }
            }
            Divider()
            Button {
                textBatchSelection = Set(captions.map(\.id)); showTextBatchSheet = true
            } label: {
                Label("다른 자막에 스타일 적용", systemImage: "checklist")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
            }.disabled(captions.isEmpty)
            Text("현재 스타일을 선택한 자막에 적용합니다. 내용·표시 시간·위치·키프레임은 유지하며 잠김·숨김 자막은 제외합니다.")
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }

    func textEditorLayout(size: CGSize) -> some View {
        let landscape = EditorAdaptiveLayout.isLandscape(size)
        let typing = textUsesSoftwareKeyboardLayout
        // 입력 탭의 포커스 상태는 EditorView가 그대로 소유합니다.
        return EditorResizableSplit(size: size,
            storedFraction: typing ? (landscape ? 0.65 : 0.73) : sharedDetailFraction(landscape: landscape),
            defaultFraction: sharedDetailDefault(landscape: landscape), label: "텍스트 편집 패널 크기",
            save: { fraction in
                if !typing { saveSharedDetailFraction(fraction, landscape: landscape) }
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
    let current: UIColor
    let transparent: Bool
    let selectedHex: String
    let resetLabel: String
    let isReset: Bool
    let onColor: (String) -> Void
    let onHex: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ColorPicker("사용자 지정", selection: Binding(
                get: { Color(uiColor: transparent ? UIColor.white : current.withAlphaComponent(1)) },
                set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) { onColor(hex) }
                }), supportsOpacity: false)
                .font(.system(size: 12, weight: .medium))
            Button(action: onHex) {
                Text(transparent ? "HEX" : "#\(selectedHex)").font(.system(size: 11, design: .monospaced))
                    .padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).accessibilityLabel("HEX 색상 코드 입력")
            Button(action: onReset) {
                Text(LocalizedStringKey(resetLabel)).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isReset ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(minHeight: 36)
            }.buttonStyle(.plain)
                .accessibilityAddTraits(isReset ? .isSelected : [])
        }.padding(.horizontal, 12)
    }
}

struct SharedTextColorSwatches: View {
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
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(38), spacing: 5), GridItem(.fixed(38), spacing: 5)], spacing: 7) {
                if allowsTransparent {
                    Button(action: onTransparent) {
                        ZStack {
                            Circle().fill(AppTheme.elevated)
                            Image(systemName: "nosign").font(.system(size: 18, weight: .medium)).foregroundStyle(AppTheme.primaryText)
                        }.frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(transparent ? AppTheme.accent : AppTheme.line, lineWidth: transparent ? 2 : 1))
                    }.buttonStyle(.plain).accessibilityLabel("배경 없음")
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
    let title: String
    let hex: String
    let fallback: String
    let change: (String) -> Void
    @State private var showHex = false
    @State private var hexDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .semibold))
            SharedTextColorControls(current: OverlayArtwork.color(hex: hex) ?? .white,
                transparent: false, selectedHex: hex, resetLabel: "기본값", isReset: hex == fallback,
                onColor: change, onHex: { hexDraft = hex; showHex = true }, onReset: { change(fallback) })
            SharedTextColorSwatches(selectedHex: hex, label: title, allowsTransparent: false, transparent: false,
                                   onColor: change, onTransparent: {})
                .frame(height: 83)
        }.alert(title + " HEX 색상", isPresented: $showHex) {
            TextField("RRGGBB", text: $hexDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("취소", role: .cancel) {}
            Button("적용") { if let value = OverlayArtwork.normalizedHex(hexDraft) { change(value) } }
                .disabled(OverlayArtwork.normalizedHex(hexDraft) == nil)
        }
    }
}

private struct TextStyleBatchSheet: View {
    let items: [CanvasOverlay]
    @Binding var selection: Set<UUID>
    let apply: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: "자막 서식 일괄 적용", subtitle: FrameLocalization.format("%lld개 선택", selection.count)) {
                EditorHeaderActionButton(.cancel, label: "취소", action: cancel)
            } trailing: {
                EditorHeaderActionButton(.confirm, label: "적용", action: apply).disabled(selection.isEmpty)
            }
            HStack {
                Button("전체 선택") { selection = Set(items.map(\.id)) }
                Spacer()
                Button("전체 해제") { selection.removeAll() }
            }.font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent).padding()
            List(items) { item in
                Button {
                    if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
                } label: {
                    HStack {
                        Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selection.contains(item.id) ? AppTheme.accent : AppTheme.secondaryText)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.text ?? "").lineLimit(2)
                            Text((item.visibleFrom ?? 0).timeLabel + " · " + FrameLocalization.text(item.subtitleRole == "translation" ? FrameLocalization.text("번역") : FrameLocalization.text("자막")))
                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        }
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.listStyle(.plain)
            Text("편집기의 확인 버튼을 눌러야 프로젝트에 저장됩니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText).padding()
        }.background(AppTheme.background)
    }
}
